const fs = require('fs');
const path = require('path');
const { execFile } = require('child_process');

const ADMIN_SHARE = 'C' + String.fromCharCode(36);
const REMOTE_DIR = 'C:\\OnPcAgent';
const SERVICE_NAME = 'OnPcAgent';

function run(cmd, args, timeout = 25000) {
  return new Promise((resolve) => {
    execFile(cmd, args, { timeout, windowsHide: true, encoding: 'latin1' }, (error, stdout, stderr) => {
      resolve({ ok: !error, out: ((stdout || '') + (stderr || '')).trim() });
    });
  });
}

function friendlyError(text) {
  const t = text || '';
  if (/1326|logon failure|nome de usu/i.test(t)) return 'Usuário ou senha incorretos';
  if (/5\b|access is denied|acesso negado/i.test(t)) return 'Acesso negado (sem permissão de administrador no micro alvo)';
  if (/53\b|network path|caminho de rede/i.test(t)) return 'Computador inacessível (firewall ou porta 445 bloqueada)';
  if (/1219/.test(t)) return 'Sessão anterior ativa no micro. Tente novamente em alguns segundos.';
  if (/1056/.test(t)) return 'O serviço do agente já está em execução no micro';
  return t.split('\n')[0] || 'Falha na comunicação com o micro';
}

function readAgentFile(name, serverUrl) {
  const filePath = path.join(__dirname, '..', 'agent', name);
  const content = fs.readFileSync(filePath, 'utf8');
  return require('./config').renderAgentScript(content, serverUrl);
}

/**
 * Instala o agente no computador remoto via compartilhamento administrativo C$
 * e registra como Serviço Nativo do Windows (OnPcAgent) via sc.exe sobre SMB.
 */
async function installRemote(ip, username, password, serverUrl) {
  const unc = '\\\\' + ip + '\\' + ADMIN_SHARE;
  const ipc = '\\\\' + ip + '\\IPC$';
  const user = username.includes('\\') ? username : username;
  const steps = [];

  try {
    // 1. Limpa conexões antigas com o IP se houver
    await run('net', ['use', unc, '/delete', '/y']);
    await run('net', ['use', ipc, '/delete', '/y']);

    // 2. Conecta no C$ e no IPC$ com as credenciais
    const connC = await run('net', ['use', unc, password, '/user:' + user, '/persistent:no']);
    if (!connC.ok) {
      return { ip, ok: false, error: friendlyError(connC.out), steps };
    }
    await run('net', ['use', ipc, password, '/user:' + user, '/persistent:no']);
    steps.push('conectado');

    // 3. Para serviço existente antes de copiar para evitar arquivo travado (EBUSY)
    await run('sc.exe', ['\\\\' + ip, 'stop', SERVICE_NAME]);
    await new Promise(r => setTimeout(r, 600));

    // 4. Copia agent.ps1 e OnPcAgent.exe para C:\OnPcAgent
    try {
      const dir = path.join(unc, 'OnPcAgent');
      if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });

      // Copia agent.ps1 com URL do servidor injetada
      fs.writeFileSync(path.join(dir, 'agent.ps1'), readAgentFile('agent.ps1', serverUrl), 'utf8');

      // Se a máquina usa agente dedicado Windows 7, atualiza agent-win7.ps1 também
      const isWin7Agent = fs.existsSync(path.join(dir, 'agent-win7.ps1'));
      if (isWin7Agent) {
        fs.writeFileSync(path.join(dir, 'agent-win7.ps1'), readAgentFile('agent-win7.ps1', serverUrl), 'utf8');
      }

      // Remove servidor descoberto anteriormente (passa a valer o desta instalação)
      try { fs.unlinkSync(path.join(dir, 'server.txt')); } catch (e) {}
      try { fs.unlinkSync(path.join(dir, 'baked.txt')); } catch (e) {}

      // Copia o binário de serviço compatível (Win7 se já usava Win7, senão padrão)
      const exeName = (isWin7Agent && fs.existsSync(path.join(dir, 'OnPcAgent-Win7.exe')))
        ? 'OnPcAgent-Win7.exe'
        : 'OnPcAgent.exe';
      const exeSource = path.join(__dirname, '..', 'agent', exeName);
      if (fs.existsSync(exeSource)) {
        try {
          fs.copyFileSync(exeSource, path.join(dir, exeName));
        } catch (eLocked) {
          console.log(`[Deployer] ${exeName} já presente em ${ip}`);
        }
      }

      // Redundância: Script na pasta Inicializar (Startup) de todos os usuários
      try {
        const startupDir = path.join(unc, 'ProgramData', 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup');
        if (fs.existsSync(startupDir)) {
          const psFile = isWin7Agent ? 'agent-win7.ps1' : 'agent.ps1';
          const startupBat = `@echo off\r\nstart /b powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\\OnPcAgent\\${psFile}"\r\n`;
          fs.writeFileSync(path.join(startupDir, 'OnPcAgent.cmd'), startupBat, 'ascii');
        }
      } catch (e) {
        // Inicializar opcional
      }

      steps.push('arquivos copiados');
    } catch (e) {
      return { ip, ok: false, error: 'Falha ao copiar arquivos: ' + e.message, steps };
    }

    // 4. Cria e inicia o Serviço Nativo do Windows via sc.exe remoto
    const serviceExe = fs.existsSync(path.join(unc, 'OnPcAgent', 'OnPcAgent-Win7.exe')) &&
      fs.existsSync(path.join(unc, 'OnPcAgent', 'agent-win7.ps1'))
      ? 'OnPcAgent-Win7.exe'
      : 'OnPcAgent.exe';

    await run('sc.exe', ['\\\\' + ip, 'stop', SERVICE_NAME]);
    await run('sc.exe', ['\\\\' + ip, 'delete', SERVICE_NAME]);

    const created = await run('sc.exe', [
      '\\\\' + ip, 'create', SERVICE_NAME,
      'binPath=', REMOTE_DIR + '\\' + serviceExe,
      'start=', 'auto',
      'DisplayName=', 'On-PC Monitor Agent'
    ]);

    if (!created.ok && !/1073|já existe/i.test(created.out)) {
      return { ip, ok: false, error: 'Falha ao registrar serviço: ' + friendlyError(created.out), steps };
    }
    steps.push('serviço criado');

    const started = await run('sc.exe', ['\\\\' + ip, 'start', SERVICE_NAME]);
    if (!started.ok && !/1056|já está em execução/i.test(started.out)) {
      steps.push('serviço inicializando');
    } else {
      steps.push('agente ativo');
    }

    // 5. Redundância para Windows 11: cria e inicia Tarefa Agendada SYSTEM (OnPcAgentTask)
    // Caso o Windows Defender bloqueie OnPcAgent.exe, o powershell.exe assinado pela Microsoft
    // garante monitoramento + liberação no Defender + aplicação do papel de parede.
    const psTarget = fs.existsSync(path.join(unc, 'OnPcAgent', 'agent-win7.ps1')) ? 'agent-win7.ps1' : 'agent.ps1';
    const taskCmd = `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "${REMOTE_DIR}\\${psTarget}"`;
    await run('schtasks.exe', [
      '/s', ip, '/u', user, '/p', password,
      '/create', '/tn', 'OnPcAgentTask', '/tr', taskCmd,
      '/sc', 'ONSTART', '/ru', 'SYSTEM', '/f'
    ]);
    await run('schtasks.exe', ['/s', ip, '/u', user, '/p', password, '/run', '/tn', 'OnPcAgentTask']);

    return { ip, ok: true, steps };
  } catch (err) {
    return { ip, ok: false, error: err.message, steps };
  } finally {
    // Desconecta compartilhamentos temporários
    await run('net', ['use', unc, '/delete', '/y']);
    await run('net', ['use', ipc, '/delete', '/y']);
  }
}

// Instala em vários micros com concorrência controlada
async function installMany(ips, username, password, serverUrl, onResult, concurrency = 4) {
  const results = [];
  let cursor = 0;

  async function worker() {
    while (cursor < ips.length) {
      const ip = ips[cursor++];
      const result = await installRemote(ip, username, password, serverUrl);
      results.push(result);
      if (onResult) onResult(result, results.length, ips.length);
    }
  }

  await Promise.all(Array.from({ length: Math.min(concurrency, ips.length) }, worker));
  return results;
}

module.exports = { installRemote, installMany };
