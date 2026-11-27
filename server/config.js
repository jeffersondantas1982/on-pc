/**
 * Configuração persistente do servidor On-PC (data/config.json).
 * - port:        porta HTTP do painel / API
 * - serverIp:    IP fixo do servidor ('' = detectar automaticamente)
 * - rangeStart / rangeEnd: faixa de IPs da rede onde estão os micros
 * - autoAnnounce: anuncia periodicamente o servidor para a faixa (UDP)
 * - serverId:    identificador único deste servidor (gravado nos agentes)
 */
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const CONFIG_PATH = path.join(__dirname, '..', 'data', 'config.json');

// Portas UDP fixas de descoberta (não mudam junto com a porta HTTP)
const DISCOVERY_PORT = 41234; // servidor escuta pedidos dos agentes
const AGENT_PORT = 41235;     // agentes escutam anúncios do servidor

const DEFAULTS = {
  port: 3000,
  serverIp: '',
  rangeStart: '',
  rangeEnd: '',
  autoAnnounce: true,
  serverId: ''
};

let current = null;

function load() {
  let data = {};
  try {
    if (fs.existsSync(CONFIG_PATH)) {
      data = JSON.parse(fs.readFileSync(CONFIG_PATH, 'utf8')) || {};
    }
  } catch (e) {
    console.error('[Config] config.json inválido, usando padrões:', e.message);
  }
  current = { ...DEFAULTS, ...data };
  if (!current.serverId) {
    current.serverId = crypto.randomBytes(8).toString('hex');
    save(current);
  }
  return current;
}

function save(cfg) {
  const dir = path.dirname(CONFIG_PATH);
  if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(CONFIG_PATH, JSON.stringify(cfg, null, 2), 'utf8');
}

function get() {
  return current || load();
}

function update(patch) {
  const next = { ...get(), ...patch };
  save(next);
  current = next;
  return current;
}

/**
 * Injeta URL do servidor e serverId nos scripts do agente antes de enviá-los
 */
function renderAgentScript(content, serverUrl) {
  return String(content)
    .replace(/http:\/\/172\.17\.27\.208:3000/g, serverUrl)
    .replace(/__ONPC_SERVER_ID__/g, get().serverId);
}

module.exports = { get, update, load, renderAgentScript, DISCOVERY_PORT, AGENT_PORT, CONFIG_PATH };
