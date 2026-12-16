const express = require('express');
const http = require('http');
const { Server } = require('socket.io');
const cors = require('cors');
const path = require('path');
const fs = require('fs');

const config = require('./config');
const db = require('./database');
const {
  getServerIp, sendWol, listInterfaces, rangeBroadcast, suggestRange, isIpv4, ipToNum
} = require('./network-utils');
const ComputerMonitor = require('./monitor');
const { scanRange } = require('./scanner');
const { installMany } = require('./deployer');
const Discovery = require('./discovery');

// Fila de comandos remotos pendentes para envio via Heartbeat
const pendingCommands = new Map(); // key: HOSTNAME_UPPER -> { action: 'restart' | 'shutdown', createdAt: Date.now() }
// Registro de computadores que já receberam ordem de migração para outro servidor
const migratedHosts = new Map(); // key: HOSTNAME_UPPER -> { hostname, ip, at }

const app = express();
const server = http.createServer(app);
const io = new Server(server, {
  cors: { origin: '*', methods: ['GET', 'POST', 'PUT', 'DELETE'] }
});

// Porta: variável de ambiente PORT (se definida) tem prioridade sobre data/config.json
const PORT_FROM_ENV = !!process.env.PORT;
const PORT = Number(process.env.PORT) || Number(config.get().port) || 3000;
const monitor = new ComputerMonitor(io);
const discovery = new Discovery(() => PORT);

// IP do servidor nesta rede (fixo nas configurações ou detectado automaticamente)
function getLocalIp(targetIp) {
  return getServerIp(config.get().serverIp, targetIp);
}

// Middlewares
app.use(cors());
app.use(express.json({ limit: '25mb' }));
app.use(express.urlencoded({ extended: true, limit: '25mb' }));

// Serve frontend dashboard
app.use(express.static(path.join(__dirname, '..', 'public')));

// Rota dedicada para Modo TV / Totem
app.get(['/tv', '/totem'], (req, res) => {
  res.sendFile(path.join(__dirname, '..', 'public', 'tv.html'));
});

// Helper to get real server LAN URL (never localhost so clients on the network connect properly)
function getRealServerUrl(req) {
  const localIp = getLocalIp();
  let host = req.query.host || req.headers.host || `${localIp}:${PORT}`;
  if (host.startsWith('localhost') || host.startsWith('127.0.0.1')) {
    host = `${localIp}:${PORT}`;
  }
  return `http://${host}`;
}

// Quando há migração ativa para outro servidor, os scripts baixados pelos agentes
// já saem apontando para o novo servidor (URL + serverId de destino)
function getAgentDownloadTarget(req) {
  const cfg = config.get();
  if (cfg.migrateTo) {
    return {
      serverUrl: cfg.migrateTo.replace(/\/+$/, ''),
      serverId: cfg.migrateServerId || ''
    };
  }
  return {
    serverUrl: getRealServerUrl(req),
    serverId: undefined
  };
}

// ==========================================
// AGENT DOWNLOADS FOR CLIENT COMPUTERS
// ==========================================

// 1. Standalone PowerShell Agent script
app.get('/download/agent.ps1', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'agent.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.setHeader('Content-Disposition', 'attachment; filename="agent.ps1"');
  res.send(content);
});

// 2. 1-Click Installer .bat
app.get('/download/install.bat', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'install-agent.bat');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.setHeader('Content-Disposition', 'attachment; filename="install-agent.bat"');
  res.send(content);
});

// 3. One-liner PowerShell installer
app.get('/download/install.ps1', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'install.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.send(content);
});

// 4. Native Windows Service Executable
app.get('/download/OnPcAgent.exe', (req, res) => {
  const filePath = path.join(__dirname, '..', 'agent', 'OnPcAgent.exe');
  if (!fs.existsSync(filePath)) {
    return res.status(404).send('OnPcAgent.exe não encontrado');
  }
  res.setHeader('Content-Type', 'application/octet-stream');
  res.setHeader('Content-Disposition', 'attachment; filename="OnPcAgent.exe"');
  res.sendFile(filePath);
});

// 5. One-liner PowerShell Updater (WoL enable + Agent update)
function serveUpdateScript(req, res) {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'update.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.send(content);
}
app.get('/download/update.ps1', serveUpdateScript);
app.get('/update', serveUpdateScript);

// ==========================================
// DEDICATED WINDOWS 7 AGENT DOWNLOADS
// ==========================================
app.get('/download/agent-win7.ps1', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'agent-win7.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.setHeader('Content-Disposition', 'attachment; filename="agent-win7.ps1"');
  res.send(content);
});

app.get('/download/install-win7.bat', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'install-win7.bat');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.setHeader('Content-Disposition', 'attachment; filename="install-win7.bat"');
  res.send(content);
});

app.get('/download/install-win7.ps1', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'install-win7.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.send(content);
});
app.get('/win7', (req, res) => {
  const target = getAgentDownloadTarget(req);
  const filePath = path.join(__dirname, '..', 'agent', 'install-win7.ps1');
  let content = fs.readFileSync(filePath, 'utf8');
  content = config.renderAgentScript(content, target.serverUrl, target.serverId);
  res.setHeader('Content-Type', 'text/plain; charset=utf-8');
  res.send(content);
});

app.get('/download/OnPcAgent-Win7.exe', (req, res) => {
  const filePath = path.join(__dirname, '..', 'agent', 'OnPcAgent-Win7.exe');
  if (!fs.existsSync(filePath)) {
    return res.status(404).send('OnPcAgent-Win7.exe não encontrado');
  }
  res.setHeader('Content-Type', 'application/octet-stream');
  res.setHeader('Content-Disposition', 'attachment; filename="OnPcAgent-Win7.exe"');
  res.sendFile(filePath);
});

// 6. Corporate Desktop Wallpaper download
app.get('/download/wallpaper.jpg', (req, res) => {
  const wpPath = path.join(__dirname, '..', 'data', 'wallpaper.jpg');
  if (!fs.existsSync(wpPath)) {
    return res.status(404).send('Papel de parede não configurado');
  }
  res.setHeader('Content-Type', 'image/jpeg');
  res.setHeader('Cache-Control', 'public, max-age=30');
  res.sendFile(wpPath);
});

// ==========================================
// REST API (COMPUTERS ONLY)
// ==========================================

// 1. Heartbeat from PCs
app.post('/api/heartbeat', (req, res) => {
  try {
    const { 
      hostname, ip, mac, os, user, 
      cpu_usage, memory_usage, disk_usage, disk_free, temperature, uptime,
      wallpaper_synced_ver
    } = req.body;

    if (!hostname) {
      return res.status(400).json({ error: 'Hostname é obrigatório' });
    }

    const clientIp = (ip && ip !== '127.0.0.1')
      ? ip
      : req.ip.replace('::ffff:', '') || '127.0.0.1';

    const { computer, statusChanged } = db.recordHeartbeat({
      hostname,
      ip: clientIp,
      mac,
      os,
      user,
      cpu_usage,
      memory_usage,
      disk_usage,
      disk_free,
      temperature,
      uptime
    });

    // Registra versão do papel de parede sincronizada pelo agente
    if (wallpaper_synced_ver !== undefined) {
      db.updateWallpaperSync(hostname, wallpaper_synced_ver);
    }

    // Notify connected frontend clients
    io.emit('computer_updated', computer);
    if (statusChanged) {
      io.emit('stats_updated', db.getStats());
      io.emit('logs_updated', db.getRecentLogs(10));
    }

    // Verifica se há comando pendente na fila para este computador
    const hostKey = hostname.toUpperCase();
    let commandToSend = null;
    if (pendingCommands.has(hostKey)) {
      const cmd = pendingCommands.get(hostKey);
      if (Date.now() - cmd.createdAt < 3 * 60 * 1000) {
        commandToSend = cmd.action;
      }
      pendingCommands.delete(hostKey);
    }

    // Se a migração para outro servidor estiver ativa, ordena atualização imediata do agente
    // (compatível com 100% dos agentes já instalados — inclusive versões antigas e Win 7)
    const cfg = config.get();
    let redirectUrl = null;
    if (cfg.migrateTo) {
      const targetBase = cfg.migrateTo.replace(/\/+$/, '');
      redirectUrl = `${targetBase}/api/heartbeat`;
      commandToSend = 'update';
      const isNew = !migratedHosts.has(hostKey);
      migratedHosts.set(hostKey, { hostname, ip: clientIp, at: Date.now() });
      if (isNew) {
        db.addLog(computer.id, computer.name || hostname, 'config', `Ordem de migração enviada para ${targetBase}`);
        io.emit('logs_updated', db.getRecentLogs(10));
      }
      io.emit('migration_progress', {
        migrateTo: targetBase,
        count: migratedHosts.size,
        lastHost: computer.name || hostname,
        lastIp: clientIp
      });
    }

    // Dados do papel de parede corporativo padronizado
    const wpSettings = db.getWallpaperSettings();
    const serverUrl = getRealServerUrl(req);

    res.json({
      success: true,
      timestamp: Date.now(),
      command: commandToSend,
      redirect_url: redirectUrl,
      wallpaper: wpSettings.enabled ? {
        enabled: true,
        version: wpSettings.version,
        style: wpSettings.style || 'Fill',
        url: `${serverUrl}/download/wallpaper.jpg?v=${wpSettings.version}`
      } : {
        enabled: false,
        version: wpSettings.version
      }
    });
  } catch (err) {
    console.error('Erro no heartbeat:', err);
    res.status(500).json({ error: 'Erro ao processar heartbeat' });
  }
});

// 2. Get all computers
app.get('/api/computers', (req, res) => {
  try {
    res.json({
      computers: db.getAllComputers(),
      stats: db.getStats()
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Alias for backwards compatibility
app.get('/api/devices', (req, res) => {
  try {
    res.json({
      devices: db.getAllComputers(),
      stats: db.getStats()
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 3. Stats summary
app.get('/api/stats', (req, res) => {
  try {
    res.json(db.getStats());
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 4. Server Info
app.get('/api/server-info', (req, res) => {
  const localIp = getLocalIp();
  res.json({
    serverIp: localIp,
    port: PORT,
    serverUrl: `http://${localIp}:${PORT}`,
    uptime: Math.round(process.uptime())
  });
});

// 5. Update PC metadata (Name, Department, Notes)
app.put('/api/computers/:id', (req, res) => {
  try {
    const id = parseInt(req.params.id, 10);
    const updated = db.updateComputerMetadata(id, req.body);
    if (!updated) return res.status(404).json({ error: 'Computador não encontrado' });

    io.emit('computer_updated', updated);
    res.json(updated);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.put('/api/devices/:id', (req, res) => {
  try {
    const id = parseInt(req.params.id, 10);
    const updated = db.updateComputerMetadata(id, req.body);
    if (!updated) return res.status(404).json({ error: 'Computador não encontrado' });

    io.emit('computer_updated', updated);
    res.json(updated);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 6. Delete a computer from list
app.delete('/api/computers/:id', (req, res) => {
  try {
    const id = parseInt(req.params.id, 10);
    const success = db.deleteComputer(id);
    if (!success) return res.status(404).json({ error: 'Computador não encontrado' });

    io.emit('computer_deleted', { id });
    io.emit('stats_updated', db.getStats());
    res.json({ success: true, id });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.delete('/api/devices/:id', (req, res) => {
  try {
    const id = parseInt(req.params.id, 10);
    const success = db.deleteComputer(id);
    if (!success) return res.status(404).json({ error: 'Computador não encontrado' });

    io.emit('computer_deleted', { id });
    io.emit('stats_updated', db.getStats());
    res.json({ success: true, id });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// 7. Ações Remotas no Computador (Ligar via Wake-on-LAN, Reiniciar, Desligar)
async function handleComputerAction(req, res) {
  try {
    const id = parseInt(req.params.id, 10);
    const { action } = req.body || {}; // 'wake', 'restart', 'shutdown'
    const computer = db.getComputerById(id);

    if (!computer) {
      return res.status(404).json({ error: 'Computador não encontrado' });
    }

    const hostKey = computer.hostname.toUpperCase();
    const pcName = computer.name || computer.hostname;

    if (action === 'wake') {
      let mac = computer.mac;
      // Se não tiver MAC no banco, busca na tabela ARP local
      if (!mac) {
        try {
          const { execSync } = require('child_process');
          const arpOut = execSync('arp -a', { encoding: 'latin1' });
          const re = new RegExp(`${computer.ip.replace(/\\./g, '\\\\.')}\\s+([0-9a-f]{2}(?:-[0-9a-f]{2}){5})`, 'i');
          const m = re.exec(arpOut);
          if (m) mac = m[1].replace(/-/g, ':');
        } catch (e) {}
      }

      if (!mac) {
        return res.status(400).json({ 
          error: `Endereço MAC não encontrado para ${pcName}. O computador precisa ligar uma vez para registrar seu MAC.` 
        });
      }

      const cfgNet = config.get();
      await sendWol(mac, [rangeBroadcast(cfgNet.rangeStart, cfgNet.rangeEnd)]);
      db.addLog(computer.id, pcName, 'wake', `Comando de inicialização (Wake-on-LAN) enviado para o MAC ${mac}`);
      io.emit('logs_updated', db.getRecentLogs(10));

      return res.json({ 
        success: true, 
        message: `Sinal Wake-on-LAN (Ligar) transmitido com sucesso para ${pcName} (${mac})!` 
      });
    }

    if (action === 'restart' || action === 'shutdown') {
      // 1. Armazena na fila para o agente executar no próximo Heartbeat (garantido mesmo com firewall)
      pendingCommands.set(hostKey, { action, createdAt: Date.now() });

      // 2. Tenta também acionamento direto via RPC/SMB caso as portas estejam abertas
      try {
        const { execFile } = require('child_process');
        const flag = action === 'restart' ? '/r' : '/s';
        execFile('shutdown.exe', ['/m', `\\\\${computer.ip}`, flag, '/t', '5', '/f', '/c', 'Solicitado pelo painel On-PC'], { timeout: 3000 }, () => {});
      } catch (e) {}

      const label = action === 'restart' ? 'reinicialização' : 'desligamento';
      db.addLog(computer.id, pcName, action, `Ordem de ${label} enviada via painel.`);
      io.emit('logs_updated', db.getRecentLogs(10));

      return res.json({ 
        success: true, 
        message: `Ordem de ${label} enviada para ${pcName}! O computador executará em segundos.` 
      });
    }

    if (action === 'enable_wol' || action === 'update') {
      pendingCommands.set(hostKey, { action, createdAt: Date.now() });
      const label = action === 'enable_wol' ? 'ativação do Wake-on-LAN' : 'atualização do agente';
      db.addLog(computer.id, pcName, action, `Solicitação de ${label} enviada via painel.`);
      io.emit('logs_updated', db.getRecentLogs(10));

      return res.json({ 
        success: true, 
        message: `Ordem de ${label} enviada para ${pcName}! O agente executará no próximo contato.` 
      });
    }

    return res.status(400).json({ error: 'Ação inválida. Use wake, restart, shutdown, enable_wol ou update.' });
  } catch (err) {
    console.error('Erro ao executar ação no computador:', err);
    res.status(500).json({ error: err.message });
  }
}

app.post('/api/computers/:id/action', handleComputerAction);
app.post('/api/devices/:id/action', handleComputerAction);

// 8. Varredura por faixa de IP
let scanning = false;
app.post('/api/scan', async (req, res) => {
  if (scanning) return res.status(409).json({ error: 'Já existe uma varredura em andamento' });
  const { startIp, endIp } = req.body || {};
  scanning = true;
  try {
    const known = new Map(db.getAllComputers().map(c => [c.ip, c]));
    const result = await scanRange(startIp, endIp, (p) => {
      io.emit('scan_progress', { done: p.done, total: p.total });
    });
    const hosts = result.found.map(h => {
      const reg = known.get(h.ip);
      return { ...h, registered: !!reg, registeredName: reg ? (reg.name || reg.hostname) : null };
    });
    res.json({ total: result.total, hosts });
  } catch (err) {
    res.status(400).json({ error: err.message });
  } finally {
    scanning = false;
  }
});

// 9. Instalação remota do agente (credenciais usadas só em memória)
let deploying = false;
app.post('/api/deploy', async (req, res) => {
  if (deploying) return res.status(409).json({ error: 'Já existe uma instalação em andamento' });
  const { ips, username, password } = req.body || {};
  if (!Array.isArray(ips) || ips.length === 0) return res.status(400).json({ error: 'Selecione ao menos um micro' });
  if (ips.length > 200) return res.status(400).json({ error: 'Máximo de 200 micros por instalação' });
  if (!username || !password) return res.status(400).json({ error: 'Informe usuário e senha' });
  if (!ips.every(ip => /^\d{1,3}(\.\d{1,3}){3}$/.test(ip))) return res.status(400).json({ error: 'Lista de IPs inválida' });

  deploying = true;
  try {
    const serverUrl = getRealServerUrl(req);
    const results = await installMany(ips, username, password, serverUrl, (r, done, total) => {
      io.emit('deploy_progress', { ...r, done, total });
    });
    res.json({ results });
  } catch (err) {
    res.status(500).json({ error: err.message });
  } finally {
    deploying = false;
  }
});

// 10. Configurações de Papel de Parede Corporativo
app.get('/api/settings/wallpaper', (req, res) => {
  try {
    const settings = db.getWallpaperSettings();
    const wpPath = path.join(__dirname, '..', 'data', 'wallpaper.jpg');
    const hasImage = fs.existsSync(wpPath);
    res.json({
      ...settings,
      hasImage,
      previewUrl: hasImage ? `/download/wallpaper.jpg?v=${settings.version || 1}` : null
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/settings/wallpaper', (req, res) => {
  try {
    const { enabled, style, imageBase64, forceApply } = req.body;
    const wpPath = path.join(__dirname, '..', 'data', 'wallpaper.jpg');

    if (imageBase64) {
      const base64Data = imageBase64.replace(/^data:image\/\w+;base64,/, '');
      const buffer = Buffer.from(base64Data, 'base64');
      fs.writeFileSync(wpPath, buffer);
    }

    const current = db.getWallpaperSettings();
    const newVersion = (imageBase64 || forceApply) ? Date.now() : (current.version || 1);

    const updated = db.setWallpaperSettings({
      enabled: enabled !== undefined ? !!enabled : current.enabled,
      style: style || current.style || 'Fill',
      version: newVersion
    });

    db.addLog(
      null, 
      'Servidor', 
      'config', 
      `Papel de parede corporativo atualizado (Ativo: ${updated.enabled ? 'Sim' : 'Não'}, Estilo: ${updated.style}, Versão: ${updated.version})`
    );
    io.emit('logs_updated', db.getRecentLogs(10));
    
    io.emit('wallpaper_updated', {
      ...updated,
      hasImage: fs.existsSync(wpPath),
      previewUrl: `/download/wallpaper.jpg?v=${updated.version}`
    });

    res.json({ success: true, settings: updated });
  } catch (err) {
    console.error('Erro ao salvar papel de parede:', err);
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/settings/wallpaper/apply-all', (req, res) => {
  try {
    const current = db.getWallpaperSettings();
    const updated = db.setWallpaperSettings({
      ...current,
      enabled: true,
      version: Date.now()
    });

    db.addLog(null, 'Servidor', 'config', 'Papel de parede corporativo re-disparado para toda a rede.');
    io.emit('logs_updated', db.getRecentLogs(10));
    io.emit('wallpaper_updated', {
      ...updated,
      hasImage: fs.existsSync(path.join(__dirname, '..', 'data', 'wallpaper.jpg')),
      previewUrl: `/download/wallpaper.jpg?v=${updated.version}`
    });

    res.json({ 
      success: true, 
      message: 'Ordem de aplicação de papel de parede enviada com sucesso para toda a rede!', 
      settings: updated 
    });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ==========================================
// CONFIGURAÇÃO DE REDE / PORTA / DESCOBERTA DE AGENTES
// ==========================================

// Identificação do servidor para os agentes confirmarem a descoberta
app.get('/api/agent/hello', (req, res) => {
  res.json({
    app: 'on-pc',
    serverId: config.get().serverId,
    heartbeatUrl: `http://${getLocalIp(req.ip.replace('::ffff:', ''))}:${PORT}/api/heartbeat`
  });
});

function networkSettingsPayload() {
  const cfg = config.get();
  const interfaces = listInterfaces();
  const effectiveIp = getLocalIp();
  const effIface = interfaces.find(i => i.address === effectiveIp) || interfaces[0];
  return {
    port: Number(cfg.port) || PORT,
    runningPort: PORT,
    portFromEnv: PORT_FROM_ENV,
    serverIp: cfg.serverIp || '',
    effectiveIp,
    rangeStart: cfg.rangeStart || '',
    rangeEnd: cfg.rangeEnd || '',
    autoAnnounce: cfg.autoAnnounce !== false,
    adoptAgents: cfg.adoptAgents !== false,
    migrateTo: cfg.migrateTo || '',
    migrateServerId: cfg.migrateServerId || '',
    migratedCount: migratedHosts.size,
    interfaces,
    suggestedRange: suggestRange(effIface),
    discoveryPort: config.DISCOVERY_PORT,
    agentPort: config.AGENT_PORT,
    lastAnnounce: discovery.lastAnnounce
  };
}

app.get('/api/settings/network', (req, res) => {
  try {
    res.json(networkSettingsPayload());
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/settings/network', async (req, res) => {
  try {
    const body = req.body || {};
    const port = Number(body.port);
    const serverIp = String(body.serverIp || '').trim();
    const rangeStart = String(body.rangeStart || '').trim();
    const rangeEnd = String(body.rangeEnd || '').trim();

    if (!Number.isInteger(port) || port < 1 || port > 65535) {
      return res.status(400).json({ error: 'Porta inválida (use 1 a 65535)' });
    }
    if (port === config.DISCOVERY_PORT || port === config.AGENT_PORT) {
      return res.status(400).json({ error: `As portas ${config.DISCOVERY_PORT} e ${config.AGENT_PORT} são reservadas para a descoberta dos agentes` });
    }
    if (serverIp && !isIpv4(serverIp)) {
      return res.status(400).json({ error: 'IP do servidor inválido' });
    }
    if ((rangeStart || rangeEnd) && (!isIpv4(rangeStart) || !isIpv4(rangeEnd))) {
      return res.status(400).json({ error: 'Informe IP inicial e IP final válidos para a faixa' });
    }
    if (rangeStart && ipToNum(rangeStart) > ipToNum(rangeEnd)) {
      return res.status(400).json({ error: 'O IP inicial da faixa é maior que o IP final' });
    }
    if (rangeStart && ipToNum(rangeEnd) - ipToNum(rangeStart) + 1 > 4096) {
      return res.status(400).json({ error: 'Faixa muito grande (máximo 4096 IPs)' });
    }

    const before = config.get();
    const portChanged = port !== PORT;
    if (portChanged) {
      await checkPortFree(port);
    }

    config.update({
      port,
      serverIp,
      rangeStart,
      rangeEnd,
      autoAnnounce: body.autoAnnounce !== false,
      adoptAgents: body.adoptAgents !== false
    });

    db.addLog(null, 'Servidor', 'config',
      `Rede atualizada (Porta: ${port}, IP: ${serverIp || 'automático'}, Faixa: ${rangeStart ? rangeStart + ' - ' + rangeEnd : 'não definida'})`);
    io.emit('logs_updated', db.getRecentLogs(10));

    if (portChanged && !PORT_FROM_ENV) {
      const newUrl = `http://${getLocalIp()}:${port}`;
      res.json({ success: true, restarting: true, newUrl, settings: networkSettingsPayload() });
      io.emit('server_restarting', { newUrl, port });
      restartServer();
      return;
    }

    // Mesmo sem troca de porta: avisa os agentes imediatamente (novo IP / faixa)
    let announce = null;
    if (before.serverIp !== serverIp || before.rangeStart !== rangeStart || before.rangeEnd !== rangeEnd) {
      announce = await discovery.announce();
    }
    res.json({ success: true, restarting: false, announce, settings: networkSettingsPayload() });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

// Procurar agentes agora (anuncia o servidor para a faixa configurada ou informada)
app.post('/api/discovery/announce', async (req, res) => {
  try {
    const { rangeStart, rangeEnd } = req.body || {};
    if ((rangeStart || rangeEnd) && (!isIpv4(rangeStart) || !isIpv4(rangeEnd))) {
      return res.status(400).json({ error: 'Faixa de IP inválida' });
    }
    const result = await discovery.announce(rangeStart, rangeEnd);
    db.addLog(null, 'Servidor', 'config', `Procura de agentes enviada para ${result.targets} endereço(s)${result.range ? ' (' + result.range + ')' : ''}`);
    io.emit('logs_updated', db.getRecentLogs(10));
    res.json({ success: true, ...result });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

// Migração automática de todos os agentes conectados para outro servidor On-PC
async function probeRemoteServer(baseUrl) {
  const tryFetch = async (urlPath) => {
    const ac = new AbortController();
    const timer = setTimeout(() => ac.abort(), 3500);
    try {
      const r = await fetch(`${baseUrl}${urlPath}`, { signal: ac.signal });
      if (!r.ok) return null;
      return await r.json();
    } catch (e) {
      return null;
    } finally {
      clearTimeout(timer);
    }
  };
  const hello = await tryFetch('/api/agent/hello');
  if (hello && hello.app === 'on-pc') {
    return { reachable: true, serverId: hello.serverId || '' };
  }
  const info = await tryFetch('/api/server-info');
  if (info && info.port) {
    return { reachable: true, serverId: '' };
  }
  return { reachable: false, serverId: '' };
}

app.post('/api/settings/migrate', async (req, res) => {
  try {
    const body = req.body || {};
    let raw = String(body.targetUrl || '').trim();

    // Desativar migração
    if (!raw) {
      config.update({ migrateTo: '', migrateServerId: '' });
      migratedHosts.clear();
      db.addLog(null, 'Servidor', 'config', 'Migração automática de agentes desativada.');
      io.emit('logs_updated', db.getRecentLogs(10));
      io.emit('migration_progress', { migrateTo: '', count: 0 });
      return res.json({ success: true, settings: networkSettingsPayload() });
    }

    if (!/^https?:\/\//i.test(raw)) raw = 'http://' + raw;
    raw = raw.replace(/\/api\/heartbeat\/?$/i, '').replace(/\/+$/, '');

    let parsed;
    try {
      parsed = new URL(raw);
    } catch (e) {
      return res.status(400).json({ error: 'Endereço do novo servidor inválido. Exemplo: http://192.168.1.20:5000' });
    }
    if (!['http:', 'https:'].includes(parsed.protocol) || !parsed.hostname) {
      return res.status(400).json({ error: 'Use um endereço http://IP:PORTA válido' });
    }
    const targetUrl = `${parsed.protocol}//${parsed.host}`;

    const ownPort = String(PORT);
    const targetPort = parsed.port || (parsed.protocol === 'https:' ? '443' : '80');
    const ownIps = new Set(['localhost', '127.0.0.1', getLocalIp(), ...listInterfaces().map(i => i.address)]);
    if (ownIps.has(parsed.hostname) && targetPort === ownPort) {
      return res.status(400).json({ error: 'O endereço de destino é o mesmo deste servidor' });
    }

    const probe = await probeRemoteServer(targetUrl);
    if (!probe.reachable && !body.force) {
      return res.status(400).json({
        unreachable: true,
        error: `Não foi possível conectar em ${targetUrl}. Verifique se o novo servidor já está rodando e com a porta liberada no Firewall.`
      });
    }

    config.update({ migrateTo: targetUrl, migrateServerId: probe.serverId || '' });
    migratedHosts.clear();

    db.addLog(null, 'Servidor', 'config', `Migração automática ativada: redirecionando agentes para ${targetUrl}`);
    io.emit('logs_updated', db.getRecentLogs(10));
    io.emit('migration_progress', { migrateTo: targetUrl, count: 0 });

    // Anuncia imediatamente o novo servidor via UDP também
    discovery.announce().catch(() => {});

    res.json({
      success: true,
      reachable: probe.reachable,
      targetServerId: probe.serverId || '',
      settings: networkSettingsPayload()
    });
  } catch (err) {
    res.status(400).json({ error: err.message });
  }
});

// Verifica se a nova porta está livre antes de reiniciar
function checkPortFree(port) {
  return new Promise((resolve, reject) => {
    const tester = require('net').createServer();
    tester.once('error', (err) => {
      reject(new Error(err.code === 'EADDRINUSE'
        ? `A porta ${port} já está em uso por outro programa`
        : `Não foi possível usar a porta ${port}: ${err.message}`));
    });
    tester.once('listening', () => tester.close(() => resolve()));
    tester.listen(port, '0.0.0.0');
  });
}

// Reinicia o servidor para aplicar a nova porta
function restartServer() {
  setTimeout(() => {
    console.log('🔄 Reiniciando servidor para aplicar a nova porta...');
    try { discovery.stop(); } catch (e) {}
    try { io.close(); } catch (e) {}

    // iniciar-servidor.bat reinicia automaticamente quando o código de saída é 75
    if (process.env.ONPC_LAUNCHER === '1') {
      process.exit(75);
    }

    // Sem o .bat: inicia uma nova instância e encerra esta
    const { spawn } = require('child_process');
    const args = process.execArgv.filter(a => !a.startsWith('--watch')).concat(process.argv.slice(1));
    const child = spawn(process.execPath, args, { stdio: 'inherit', env: process.env, cwd: process.cwd() });
    child.unref();
    setTimeout(() => process.exit(0), 300);
  }, 700);
}

// Libera no Firewall do Windows a porta do painel e a porta de descoberta (requer admin)
function ensureServerFirewall(port) {
  if (process.platform !== 'win32') return;
  const { execFile } = require('child_process');
  const rules = [
    { name: `On-PC Servidor TCP ${port}`, args: ['protocol=TCP', `localport=${port}`] },
    { name: `On-PC Descoberta UDP ${config.DISCOVERY_PORT}`, args: ['protocol=UDP', `localport=${config.DISCOVERY_PORT}`] }
  ];
  for (const r of rules) {
    execFile('netsh', ['advfirewall', 'firewall', 'show', 'rule', `name=${r.name}`], { windowsHide: true }, (err) => {
      if (!err) return; // regra já existe
      execFile('netsh', ['advfirewall', 'firewall', 'add', 'rule', `name=${r.name}`, 'dir=in', 'action=allow', ...r.args],
        { windowsHide: true }, (err2) => {
          if (err2) console.log(`⚠️  Firewall: execute como Administrador para liberar "${r.name}" automaticamente.`);
          else console.log(`🛡️  Firewall: regra "${r.name}" criada.`);
        });
    });
  }
}

// 7. Activity Logs
app.get('/api/logs', (req, res) => {
  try {
    res.json(db.getRecentLogs(50));
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// Start Server
server.on('error', (err) => {
  if (err.code === 'EADDRINUSE') {
    console.error(`❌ A porta ${PORT} já está em uso. Altere "port" em data/config.json ou feche o outro programa.`);
  } else {
    console.error('❌ Erro no servidor:', err);
  }
  process.exit(1);
});

server.listen(PORT, '0.0.0.0', () => {
  const localIp = getLocalIp();
  const cfg = config.get();
  console.log('====================================================');
  console.log(`🖥️  MONITORAMENTO DE COMPUTADORES ON-PC INICIADO!`);
  console.log(`📡 Painel Local:      http://localhost:${PORT}`);
  console.log(`🌐 Painel na Rede:    http://${localIp}:${PORT}`);
  console.log(`📥 Download Agente:   http://${localIp}:${PORT}/download/install.bat`);
  console.log(`🔎 Faixa da Rede:     ${cfg.rangeStart ? cfg.rangeStart + ' - ' + cfg.rangeEnd : 'não configurada (use ⚙️ Rede no painel)'}`);
  console.log(`📢 Descoberta UDP:    ${config.DISCOVERY_PORT} (servidor) / ${config.AGENT_PORT} (agentes)`);
  if (cfg.migrateTo) {
    console.log(`🚚 MIGRAÇÃO ATIVA:    Redirecionando agentes para ${cfg.migrateTo}`);
  }
  console.log('====================================================');

  monitor.start();
  discovery.start();
  ensureServerFirewall(PORT);
});
