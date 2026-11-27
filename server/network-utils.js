const os = require('os');
const dgram = require('dgram');

// ==========================================
// Helpers de endereço IPv4
// ==========================================
function isIpv4(ip) {
  const p = String(ip || '').trim().split('.');
  return p.length === 4 && p.every(n => /^\d{1,3}$/.test(n) && Number(n) <= 255);
}

function ipToNum(ip) {
  const p = String(ip).trim().split('.').map(Number);
  return ((p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]) >>> 0;
}

function numToIp(n) {
  return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255].join('.');
}

function isVirtualName(name) {
  return /virtual|vbox|vmware|hyper-v|vethernet|loopback|wsl|docker/i.test(name);
}

/**
 * Lista as interfaces IPv4 da máquina servidora (com máscara e broadcast)
 */
function listInterfaces() {
  const result = [];
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    for (const iface of interfaces[name]) {
      const isV4 = iface.family === 'IPv4' || iface.family === 4;
      if (!isV4 || iface.internal || iface.address.startsWith('169.254')) continue;
      const ip = ipToNum(iface.address);
      const mask = ipToNum(iface.netmask || '255.255.255.0');
      const network = (ip & mask) >>> 0;
      const broadcast = (network | (~mask >>> 0)) >>> 0;
      const prefix = mask.toString(2).split('').filter(b => b === '1').length;
      result.push({
        name,
        address: iface.address,
        netmask: iface.netmask,
        prefix,
        network: numToIp(network),
        broadcast: numToIp(broadcast),
        virtual: isVirtualName(name)
      });
    }
  }
  // Placas físicas primeiro
  result.sort((a, b) => Number(a.virtual) - Number(b.virtual));
  return result;
}

/**
 * Get primary local LAN IPv4 of this server machine
 */
function getLocalIp() {
  const list = listInterfaces();
  return list.length ? list[0].address : '127.0.0.1';
}

/**
 * IP do servidor efetivo: IP fixo configurado (se existir nesta máquina),
 * senão a interface na mesma sub-rede do micro alvo, senão a interface principal.
 */
function getServerIp(configuredIp, targetIp) {
  const list = listInterfaces();
  if (configuredIp && list.some(i => i.address === configuredIp)) return configuredIp;
  if (targetIp && isIpv4(targetIp)) {
    const t = ipToNum(targetIp);
    const match = list.find(i => {
      const mask = ipToNum(i.netmask);
      return ((t & mask) >>> 0) === ((ipToNum(i.address) & mask) >>> 0);
    });
    if (match) return match.address;
  }
  if (configuredIp && isIpv4(configuredIp)) return configuredIp;
  return list.length ? list[0].address : '127.0.0.1';
}

/**
 * Broadcast que cobre a faixa inteira (menor sub-rede que contém início e fim)
 * Ex.: 192.168.0.1 - 192.168.0.254 => 192.168.0.255
 */
function rangeBroadcast(startIp, endIp) {
  if (!isIpv4(startIp) || !isIpv4(endIp)) return null;
  const s = ipToNum(startIp);
  const e = ipToNum(endIp);
  const diff = (s ^ e) >>> 0;
  let bits = 0;
  while (bits < 32 && (diff >>> bits) !== 0) bits++;
  if (bits < 8) bits = 8; // no mínimo uma /24
  const hostMask = bits >= 32 ? 0xffffffff : ((1 << bits) - 1) >>> 0;
  return numToIp((s | hostMask) >>> 0);
}

/**
 * Sugere uma faixa a partir de uma interface (limitada a uma /24 em redes grandes)
 */
function suggestRange(iface) {
  if (!iface) return { start: '', end: '' };
  let network = ipToNum(iface.network);
  let broadcast = ipToNum(iface.broadcast);
  if (iface.prefix < 22) {
    const ip = ipToNum(iface.address);
    network = (ip & 0xffffff00) >>> 0;
    broadcast = (network | 0xff) >>> 0;
  }
  return { start: numToIp(network + 1), end: numToIp(broadcast - 1) };
}

/**
 * Lista todos os IPs da faixa (com limite de segurança)
 */
function expandRange(startIp, endIp, max = 4096) {
  if (!isIpv4(startIp) || !isIpv4(endIp)) throw new Error('Faixa de IP inválida');
  const s = ipToNum(startIp);
  const e = ipToNum(endIp);
  if (s > e) throw new Error('O IP inicial é maior que o IP final');
  if (e - s + 1 > max) throw new Error('Faixa muito grande (máximo ' + max + ' IPs)');
  const list = [];
  for (let i = s; i <= e; i++) list.push(numToIp(i));
  return list;
}

/**
 * Envia Magic Packet Wake-on-LAN para ligar computador remotamente
 * extraBroadcasts: broadcasts adicionais (ex.: da faixa configurada)
 */
function sendWol(macAddress, extraBroadcasts = []) {
  return new Promise((resolve, reject) => {
    if (!macAddress) return reject(new Error('Endereço MAC não informado'));
    const cleanMac = String(macAddress).replace(/[^0-9a-fA-F]/g, '');
    if (cleanMac.length !== 12) {
      return reject(new Error(`MAC inválido: ${macAddress}`));
    }

    // Criar Magic Packet: 6 bytes 0xFF seguidos de 16 repetições do MAC
    const magicPacket = Buffer.alloc(102);
    magicPacket.fill(0xff, 0, 6);
    for (let i = 0; i < 16; i++) {
      magicPacket.write(cleanMac, 6 + i * 6, 6, 'hex');
    }

    const client = dgram.createSocket('udp4');
    client.once('error', (err) => {
      try { client.close(); } catch(e){}
      reject(err);
    });

    client.bind(() => {
      try {
        client.setBroadcast(true);
      } catch(e){}

      const hosts = new Set(['255.255.255.255']);
      (extraBroadcasts || []).filter(isIpv4).forEach(h => hosts.add(h));
      listInterfaces().forEach(i => hosts.add(i.broadcast));

      const targets = [];
      for (const host of hosts) {
        targets.push({ host, port: 9 }, { host, port: 7 });
      }

      // Envia 3 rajadas consecutivas para garantir que o switch/placa receba
      let burstsSent = 0;
      function transmitBurst() {
        for (const t of targets) {
          try {
            client.send(magicPacket, 0, magicPacket.length, t.port, t.host, () => {});
          } catch(e){}
        }
        burstsSent++;
        if (burstsSent < 3) {
          setTimeout(transmitBurst, 70);
        } else {
          setTimeout(() => {
            try { client.close(); } catch(e){}
            resolve(true);
          }, 120);
        }
      }
      transmitBurst();
    });
  });
}

module.exports = {
  isIpv4,
  ipToNum,
  numToIp,
  listInterfaces,
  getLocalIp,
  getServerIp,
  rangeBroadcast,
  suggestRange,
  expandRange,
  sendWol
};
