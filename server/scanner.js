const net = require('net');
const dns = require('dns').promises;
const { execFile } = require('child_process');

function ipToNum(ip) {
  const p = String(ip).trim().split('.').map(Number);
  if (p.length !== 4 || p.some(n => !Number.isInteger(n) || n < 0 || n > 255)) {
    throw new Error('IP inválido: ' + ip);
  }
  return ((p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]) >>> 0;
}

function numToIp(n) {
  return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255].join('.');
}

function buildIpList(startIp, endIp, max = 512) {
  const s = ipToNum(startIp);
  const e = ipToNum(endIp);
  if (s > e) throw new Error('O IP inicial é maior que o IP final');
  if (e - s + 1 > max) throw new Error('Faixa muito grande (máximo ' + max + ' IPs por varredura)');
  const list = [];
  for (let i = s; i <= e; i++) list.push(numToIp(i));
  return list;
}

function exec(cmd, args, timeout) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout, windowsHide: true, encoding: 'latin1' }, (error, stdout) => {
      resolve({ ok: !error, out: stdout || '' });
    });
  });
}

// Ping ICMP: "TTL=" aparece em qualquer idioma do Windows quando o micro responde
async function pingHost(ip) {
  const r = await exec('ping', ['-n', '1', '-w', '800', ip], 4000);
  return /TTL=/i.test(r.out);
}

function tcpCheck(host, port, timeout = 700) {
  return new Promise((resolve) => {
    const socket = new net.Socket();
    let done = false;
    const finish = (ok) => {
      if (done) return;
      done = true;
      socket.destroy();
      resolve(ok);
    };
    socket.setTimeout(timeout);
    socket.once('connect', () => finish(true));
    socket.once('timeout', () => finish(false));
    socket.once('error', () => finish(false));
    socket.connect(port, host);
  });
}

// Tabela ARP: micros da mesma sub-rede aparecem aqui mesmo bloqueando ping
async function readArpTable() {
  const r = await exec('arp', ['-a'], 8000);
  const map = new Map();
  const re = /(\d{1,3}(?:\.\d{1,3}){3})\s+([0-9a-f]{2}(?:-[0-9a-f]{2}){5})/gi;
  let m;
  while ((m = re.exec(r.out)) !== null) {
    const mac = m[2].toLowerCase();
    const isBroadcast = mac === 'ff-ff-ff-ff-ff-ff';
    const isMulticast = mac.startsWith('01-00-5e');
    if (!isBroadcast && !isMulticast) map.set(m[1], mac.toUpperCase().replace(/-/g, ':'));
  }
  return map;
}

// Nome NetBIOS (nbtstat -A): primeira entrada <00> que não seja de grupo
async function netbiosName(ip) {
  const r = await exec('nbtstat', ['-A', ip], 6000);
  const lines = r.out.split(/\r?\n/);
  for (const line of lines) {
    const m = line.match(/^\s*(\S+)\s+<00>\s+(\S+)/);
    if (m && !/GROUP|GRUPO/i.test(m[2])) return m[1].toUpperCase();
  }
  return null;
}

async function dnsName(ip) {
  try {
    const names = await Promise.race([
      dns.reverse(ip),
      new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), 1500))
    ]);
    if (names && names[0]) return names[0].split('.')[0].toUpperCase();
  } catch (e) {
    // sem DNS reverso
  }
  return null;
}

async function pool(items, limit, fn) {
  let cursor = 0;
  async function worker() {
    while (cursor < items.length) {
      const item = items[cursor++];
      await fn(item);
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
}

async function scanRange(startIp, endIp, onProgress) {
  const ips = buildIpList(startIp, endIp);
  const alive = new Map();
  let done = 0;

  // Fase 1: ping + portas SMB/RPC em paralelo
  await pool(ips, 50, async (ip) => {
    const [ping, smb, rpc] = await Promise.all([pingHost(ip), tcpCheck(ip, 445), tcpCheck(ip, 135)]);
    if (ping || smb || rpc) {
      const methods = [];
      if (ping) methods.push('ping');
      if (smb || rpc) methods.push('smb');
      alive.set(ip, { ip, methods });
    }
    done++;
    if (onProgress) onProgress({ done, total: ips.length });
  });

  // Fase 2: ARP acrescenta micros que bloqueiam ping e portas
  const arp = await readArpTable();
  for (const ip of ips) {
    const mac = arp.get(ip);
    if (!mac) continue;
    const entry = alive.get(ip) || { ip, methods: [] };
    if (!entry.methods.includes('arp')) entry.methods.push('arp');
    entry.mac = mac;
    alive.set(ip, entry);
  }

  // Fase 2b: reteste calmo das portas SMB/RPC nos micros sem resposta de porta
  // (a fase 1 usa muita concorrência e pode dar timeout em micros lentos)
  const pending = Array.from(alive.values()).filter(h => !h.methods.includes('smb'));
  await pool(pending, 8, async (h) => {
    const [smb, rpc] = await Promise.all([tcpCheck(h.ip, 445, 2500), tcpCheck(h.ip, 135, 2500)]);
    if (smb || rpc) h.methods.push('smb');
  });

  // Fase 3: nome da máquina (NetBIOS, depois DNS)
  const hosts = Array.from(alive.values());
  await pool(hosts, 10, async (h) => {
    h.hostname = (await netbiosName(h.ip)) || (await dnsName(h.ip));
    h.mac = h.mac || null;
  });

  hosts.sort((a, b) => ipToNum(a.ip) - ipToNum(b.ip));
  return { total: ips.length, found: hosts };
}

module.exports = { scanRange, buildIpList, ipToNum };
