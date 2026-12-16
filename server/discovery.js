/**
 * Descoberta automática servidor <-> agentes via UDP.
 *
 * 1. Agente sem contato com o servidor envia broadcast "ONPC_DISCOVER|<serverId>"
 *    para a porta UDP 41234. O servidor responde "ONPC_SERVER|<serverId>|<url heartbeat>".
 * 2. O servidor anuncia "ONPC_SERVER|<serverId>|<url heartbeat>" para todos os IPs
 *    da faixa configurada (porta UDP 41235 dos agentes) ao iniciar, ao trocar a
 *    porta/rede e periodicamente. Funciona inclusive entre sub-redes roteadas.
 * 3. Quando `migrateTo` está ativo, este servidor anuncia o endereço do NOVO servidor
 *    (com o serverId local para que seus próprios agentes aceitem a migração imediata).
 */
const dgram = require('dgram');
const config = require('./config');
const { expandRange, rangeBroadcast, listInterfaces, getServerIp, isIpv4 } = require('./network-utils');

class Discovery {
  constructor(getPort, log = console.log) {
    this.getPort = getPort;
    this.log = log;
    this.socket = null;
    this.timer = null;
    this.lastAnnounce = null;
  }

  heartbeatUrlFor(targetIp) {
    const cfg = config.get();
    if (cfg.migrateTo) {
      return `${cfg.migrateTo.replace(/\/+$/, '')}/api/heartbeat`;
    }
    const ip = getServerIp(cfg.serverIp, targetIp);
    return `http://${ip}:${this.getPort()}/api/heartbeat`;
  }

  message(targetIp) {
    const cfg = config.get();
    // Durante migração, assina com o serverId local para que os agentes atuais aceitem imediatamente
    const announceId = cfg.migrateTo ? cfg.serverId : cfg.serverId;
    return Buffer.from(`ONPC_SERVER|${announceId}|${this.heartbeatUrlFor(targetIp)}`, 'ascii');
  }

  start() {
    this.bind(0);
    // Anúncio inicial (servidor acabou de subir, talvez em outra rede/porta)
    setTimeout(() => this.announce().catch(() => {}), 3000);
    // Anúncio periódico
    this.timer = setInterval(() => {
      if (config.get().autoAnnounce) this.announce().catch(() => {});
    }, 60 * 1000);
  }

  bind(attempt) {
    const sock = dgram.createSocket({ type: 'udp4', reuseAddr: false });
    sock.on('error', (err) => {
      try { sock.close(); } catch (e) {}
      if (this.socket === sock) this.socket = null;
      if (attempt < 10) {
        setTimeout(() => this.bind(attempt + 1), 2000);
      } else {
        this.log(`[Descoberta] Não foi possível usar a porta UDP ${config.DISCOVERY_PORT}: ${err.message}`);
      }
    });
    sock.on('message', (buf, rinfo) => this.onMessage(buf, rinfo));
    sock.bind(config.DISCOVERY_PORT, '0.0.0.0', () => {
      try { sock.setBroadcast(true); } catch (e) {}
      this.socket = sock;
    });
  }

  onMessage(buf, rinfo) {
    const text = buf.toString('ascii').trim();
    if (!text.startsWith('ONPC_DISCOVER')) return;
    const cfg = config.get();
    const askedId = (text.split('|')[1] || '').trim();
    // Se adoptAgents estiver desativado, ignora agentes com ID de outro servidor
    if (cfg.adoptAgents === false && askedId && /^[0-9a-f]{16}$/.test(askedId) && askedId !== cfg.serverId) {
      return;
    }
    const reply = this.message(rinfo.address);
    this.socket.send(reply, 0, reply.length, rinfo.port, rinfo.address, () => {});
  }

  /**
   * Envia o anúncio para cada IP da faixa configurada (ou informada) + broadcasts.
   */
  async announce(startIp, endIp) {
    const cfg = config.get();
    const start = startIp || cfg.rangeStart;
    const end = endIp || cfg.rangeEnd;

    const sock = this.socket || await this.tempSocket();
    const targets = new Set();
    if (isIpv4(start) && isIpv4(end)) {
      expandRange(start, end).forEach(ip => targets.add(ip));
      const bc = rangeBroadcast(start, end);
      if (bc) targets.add(bc);
    }
    listInterfaces().forEach(i => targets.add(i.broadcast));
    targets.add('255.255.255.255');

    const list = Array.from(targets);
    // Envia em lotes para não estourar o buffer UDP
    for (let i = 0; i < list.length; i += 128) {
      for (const ip of list.slice(i, i + 128)) {
        const msg = this.message(ip);
        try { sock.send(msg, 0, msg.length, config.AGENT_PORT, ip, () => {}); } catch (e) {}
      }
      await new Promise(r => setTimeout(r, 15));
    }
    if (sock !== this.socket) setTimeout(() => { try { sock.close(); } catch (e) {} }, 500);

    this.lastAnnounce = { at: Date.now(), targets: list.length, range: start && end ? `${start} - ${end}` : null };
    return this.lastAnnounce;
  }

  tempSocket() {
    return new Promise((resolve) => {
      const s = dgram.createSocket('udp4');
      s.on('error', () => {});
      s.bind(0, () => {
        try { s.setBroadcast(true); } catch (e) {}
        resolve(s);
      });
    });
  }

  stop() {
    if (this.timer) clearInterval(this.timer);
    if (this.socket) try { this.socket.close(); } catch (e) {}
    this.socket = null;
  }
}

module.exports = Discovery;
