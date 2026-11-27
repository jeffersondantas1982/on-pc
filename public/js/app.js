/**
 * ==============================================================
 * ON-PC MONITOR - CONTROLE DO PAINEL DE COMPUTADORES
 * Atualizações em Tempo Real com Socket.io
 * ==============================================================
 */

// Estado Global
const state = {
  computers: [],
  stats: { total: 0, online: 0, offline: 0 },
  filter: 'all', // 'all', 'online', 'offline'
  search: '',
  department: 'all',
  sortBy: 'status', // 'status', 'name', 'ip', 'cpu', 'last_seen'
  viewMode: 'grid', // 'grid' ou 'table'
  serverInfo: null,
  socket: null,
  theme: localStorage.getItem('theme') || 'dark',
  soundEnabled: localStorage.getItem('sound_enabled') === 'true'
};

// Alertas sonoros (bips suaves)
const audioOnline = new Audio('data:audio/wav;base64,UklGRnoGAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQoGAACBhYqFbF1fdJivrJBhNjVgodDbqWE1KTqP3/S1YDYnOo3e9bRgNig7jN71tWA2KTqN3vW0YTYpOoze9bRgNik6jd71tGA2KTqN3vW0YTYp');
const audioOffline = new Audio('data:audio/wav;base64,UklGRnoGAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQoGAACBhYqFbF1fdJivrJBhNjVgodDbqWE1KTqP3/S1YDYnOo3e9bRgNig7jN71tWA2KTqN3vW0YTYpOoze9bRgNik6jd71tGA2KTqN3vW0YTYp');

document.addEventListener('DOMContentLoaded', () => {
  applyTheme(state.theme);
  initSocket();
  fetchServerInfo();
  loadComputers();
  setupEventListeners();

  // Atualizar contadores de tempo relativo ("há 10s") a cada 5 segundos
  setInterval(updateTimeAgoLabels, 5000);
});

// Alternar Tema (Dark / Light)
function applyTheme(theme) {
  state.theme = theme;
  document.documentElement.setAttribute('data-theme', theme);
  localStorage.setItem('theme', theme);
  const themeBtn = document.getElementById('btn-toggle-theme');
  if (themeBtn) {
    themeBtn.innerHTML = theme === 'light' ? '🌙' : '☀️';
    themeBtn.title = theme === 'light' ? 'Modo Escuro' : 'Modo Claro';
  }
}

// Obter Informações do Servidor
async function fetchServerInfo() {
  try {
    const res = await fetch('/api/server-info');
    state.serverInfo = await res.json();
    
    const serverBadge = document.getElementById('server-ip-badge');
    if (serverBadge && state.serverInfo) {
      serverBadge.textContent = `${state.serverInfo.serverIp}:${state.serverInfo.port}`;
    }

    const modalCmd = document.getElementById('agent-modal-cmd');
    if (modalCmd && state.serverInfo) {
      modalCmd.textContent = `[System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; (New-Object System.Net.WebClient).DownloadString('${state.serverInfo.serverUrl}/download/install.ps1') | iex`;
    }

    const modalCmdWin7 = document.getElementById('agent-win7-cmd');
    if (modalCmdWin7 && state.serverInfo) {
      modalCmdWin7.textContent = `[System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; (New-Object System.Net.WebClient).DownloadString('${state.serverInfo.serverUrl}/download/install-win7.ps1') | iex`;
    }
  } catch (err) {
    console.error('Falha ao obter info do servidor:', err);
  }
}

// Conexão WebSocket em Tempo Real
function initSocket() {
  state.socket = io();

  const statusDot = document.getElementById('socket-status-dot');
  const statusText = document.getElementById('socket-status-text');

  state.socket.on('connect', () => {
    if (statusDot) {
      statusDot.style.backgroundColor = '#10b981';
      statusDot.classList.add('pulse-indicator');
    }
    if (statusText) statusText.textContent = 'Ao Vivo';
  });

  state.socket.on('disconnect', () => {
    if (statusDot) {
      statusDot.style.backgroundColor = '#ef4444';
      statusDot.classList.remove('pulse-indicator');
    }
    if (statusText) statusText.textContent = 'Reconectando...';
  });

  state.socket.on('computer_updated', (comp) => {
    const idx = state.computers.findIndex(c => c.id === comp.id);
    const prev = idx >= 0 ? state.computers[idx] : null;

    if (idx >= 0) {
      if (prev && prev.status !== comp.status) {
        showToast(
          `🖥️ ${comp.name || comp.hostname} (${comp.ip}) está ${comp.status === 'online' ? 'LIGADO' : 'DESLIGADO'}`,
          comp.status === 'online' ? 'success' : 'error'
        );
        playAlertSound(comp.status);
      }
      state.computers[idx] = comp;
    } else {
      state.computers.push(comp);
      showToast(`Novo micro detectado na rede: ${comp.name || comp.hostname} (${comp.ip})`, 'success');
      playAlertSound('online');
    }

    renderComputers();
  });

  state.socket.on('computer_deleted', ({ id }) => {
    state.computers = state.computers.filter(c => c.id !== id);
    renderComputers();
  });

  state.socket.on('stats_updated', (stats) => {
    state.stats = stats;
    renderStats();
  });

  state.socket.on('wallpaper_updated', (settings) => {
    currentWallpaperConfig = settings;
    const modal = document.getElementById('modal-wallpaper');
    if (modal && modal.classList.contains('open')) {
      loadWallpaperSettings();
    }
  });
}

function playAlertSound(status) {
  if (!state.soundEnabled) return;
  try {
    if (status === 'online') audioOnline.play().catch(() => {});
    else audioOffline.play().catch(() => {});
  } catch {}
}

// Carregar Computadores da API
async function loadComputers() {
  try {
    const res = await fetch('/api/computers');
    const data = await res.json();
    state.computers = data.computers || [];
    state.stats = data.stats || state.stats;

    populateDepartmentsDropdown();
    renderStats();
    renderComputers();
  } catch (err) {
    console.error('Erro ao carregar computadores:', err);
    showToast('Erro ao carregar lista de computadores', 'error');
  }
}

// Atualizar Contadores do Topo
function renderStats() {
  const s = state.stats;
  setElementText('stat-total', s.total || 0);
  setElementText('stat-online', s.online || 0);
  setElementText('stat-offline', s.offline || 0);

  setElementText('badge-all', s.total || 0);
  setElementText('badge-online', s.online || 0);
  setElementText('badge-offline', s.offline || 0);
}

// Preencher Dropdown de Setores
function populateDepartmentsDropdown() {
  const depts = new Set();
  state.computers.forEach(c => {
    if (c.department && c.department.trim()) {
      depts.add(c.department.trim());
    }
  });

  const select = document.getElementById('select-department');
  if (!select) return;

  const current = state.department;
  select.innerHTML = '<option value="all">🏢 Todos os Setores</option>';
  Array.from(depts).sort().forEach(dept => {
    const opt = document.createElement('option');
    opt.value = dept;
    opt.textContent = dept;
    if (dept === current) opt.selected = true;
    select.appendChild(opt);
  });
}

// Filtrar e Ordenar Computadores
function getFilteredComputers() {
  return state.computers.filter(comp => {
    // 1. Filtro por status
    if (state.filter === 'online' && comp.status !== 'online') return false;
    if (state.filter === 'offline' && comp.status !== 'offline') return false;

    // 2. Filtro por setor
    if (state.department !== 'all' && comp.department !== state.department) return false;

    // 3. Busca por texto
    if (state.search) {
      const q = state.search.toLowerCase();
      const matchName = (comp.name || '').toLowerCase().includes(q);
      const matchHost = (comp.hostname || '').toLowerCase().includes(q);
      const matchIp = (comp.ip || '').toLowerCase().includes(q);
      const matchUser = (comp.user || '').toLowerCase().includes(q);
      const matchDept = (comp.department || '').toLowerCase().includes(q);
      if (!matchName && !matchHost && !matchIp && !matchUser && !matchDept) {
        return false;
      }
    }

    return true;
  }).sort((a, b) => {
    if (state.sortBy === 'status') {
      if (a.status !== b.status) return a.status === 'online' ? -1 : 1;
      return (a.name || a.hostname || '').localeCompare(b.name || b.hostname || '');
    }
    if (state.sortBy === 'name') {
      return (a.name || a.hostname || '').localeCompare(b.name || b.hostname || '');
    }
    if (state.sortBy === 'ip') {
      return a.ip.localeCompare(b.ip, undefined, { numeric: true });
    }
    if (state.sortBy === 'cpu') {
      return (b.cpu_usage || 0) - (a.cpu_usage || 0);
    }
    if (state.sortBy === 'last_seen') {
      return (b.last_seen || 0) - (a.last_seen || 0);
    }
    return 0;
  });
}

// Renderizar Computadores
function renderComputers() {
  const container = document.getElementById('computers-container');
  if (!container) return;

  const computers = getFilteredComputers();

  if (computers.length === 0) {
    container.innerHTML = `
      <div style="grid-column: 1 / -1; text-align: center; padding: 4rem 1rem; color: var(--text-dim);">
        <div style="font-size: 3.5rem; margin-bottom: 1rem;">🖥️</div>
        <h3 style="font-size: 1.3rem; font-weight: 700; color: var(--text-muted); margin-bottom: 0.5rem;">
          Nenhum computador encontrado
        </h3>
        <p style="font-size: 0.95rem; margin-bottom: 1.5rem;">
          Instale o agente nos computadores da rede para que eles apareçam aqui automaticamente.
        </p>
        <button class="btn btn-primary" onclick="openModal('modal-agent')">
          📥 Como Instalar nos Computadores
        </button>
      </div>
    `;
    return;
  }

  if (state.viewMode === 'table') {
    renderTableView(container, computers);
  } else {
    renderGridView(container, computers);
  }
}

// Renderizar em Modo Cards
function renderGridView(container, computers) {
  container.className = 'devices-grid';
  container.innerHTML = computers.map(comp => {
    const isOnline = comp.status === 'online';
    const timeAgo = formatTimeAgo(comp.last_seen);
    const cpu = Number(comp.cpu_usage || 0);
    const mem = Number(comp.memory_usage || 0);

    const cpuColor = cpu > 85 ? 'fill-red' : (cpu > 60 ? 'fill-yellow' : 'fill-green');
    const memColor = mem > 85 ? 'fill-red' : (mem > 60 ? 'fill-yellow' : 'fill-green');

    return `
      <div class="device-card status-${comp.status}" id="card-comp-${comp.id}">
        <div class="card-header">
          <div class="card-title-group">
            <div class="device-type-icon type-pc">
              🖥️
            </div>
            <div>
              <div class="device-name" title="${escapeHtml(comp.name || comp.hostname)}">
                ${escapeHtml(comp.name || comp.hostname)}
              </div>
              <div class="device-hostname">
                ${escapeHtml(comp.hostname)}
              </div>
            </div>
          </div>
          <div class="status-badge badge-${comp.status}">
            <span class="status-dot"></span>
            ${isOnline ? 'LIGADO' : 'DESLIGADO'}
          </div>
        </div>

        <div class="card-details">
          <div class="detail-row">
            <span class="detail-label">🌐 Endereço IP:</span>
            <span class="detail-value ip-copy" onclick="copyToClipboard('${comp.ip}')" title="Clique para copiar">
              ${comp.ip}
            </span>
          </div>

          <div class="detail-row">
            <span class="detail-label">👤 Usuário Atual:</span>
            <span class="detail-value">${escapeHtml(comp.user || 'Nenhum')}</span>
          </div>

          <div class="detail-row">
            <span class="detail-label">💻 Sistema:</span>
            <span class="detail-value" style="font-size: 0.82rem; max-width: 170px; text-overflow: ellipsis; overflow: hidden; white-space: nowrap;">
              ${escapeHtml(comp.os || 'Windows')}
            </span>
          </div>

          <div class="detail-row">
            <span class="detail-label">⏱️ Tempo Ligado:</span>
            <span class="detail-value">${formatUptime(comp.uptime)}</span>
          </div>
        </div>

        ${isOnline ? `
          <div class="metric-bars">
            <div>
              <div class="meter-header">
                <span>Uso de CPU</span>
                <span>${cpu}%</span>
              </div>
              <div class="meter-bar">
                <div class="meter-fill ${cpuColor}" style="width: ${Math.min(cpu, 100)}%;"></div>
              </div>
            </div>
            <div>
              <div class="meter-header">
                <span>Memória RAM</span>
                <span>${mem}%</span>
              </div>
              <div class="meter-bar">
                <div class="meter-fill ${memColor}" style="width: ${Math.min(mem, 100)}%;"></div>
              </div>
            </div>
          </div>
        ` : ''}

        <div class="card-footer">
          <div style="display: flex; align-items: center; gap: 0.5rem;">
            <span class="dept-tag">${escapeHtml(comp.department || 'Geral')}</span>
            <span style="font-size: 0.72rem; color: var(--text-dim);" class="time-ago" data-timestamp="${comp.last_seen || 0}">
              ${timeAgo}
            </span>
          </div>
          <div class="card-actions">
            <button class="action-btn" onclick="sendComputerAction(${comp.id}, 'wake')" title="Ligar Computador (Wake-on-LAN)" style="color: #10b981;">
              ⚡
            </button>
            <button class="action-btn" onclick="sendComputerAction(${comp.id}, 'restart')" title="Reiniciar Computador" style="color: #60a5fa;">
              🔄
            </button>
            <button class="action-btn" onclick="openEditPcModal(${comp.id})" title="Editar Nome e Setor">
              ✏️
            </button>
            <button class="action-btn delete" onclick="deleteComputer(${comp.id})" title="Remover do Painel">
              🗑️
            </button>
          </div>
        </div>
      </div>
    `;
  }).join('');
}

// Renderizar em Modo Tabela
function renderTableView(container, computers) {
  container.className = 'table-container';
  container.innerHTML = `
    <table class="devices-table">
      <thead>
        <tr>
          <th>Status</th>
          <th>Nome / Identificação</th>
          <th>Hostname</th>
          <th>Endereço IP</th>
          <th>Usuário Atual</th>
          <th>Setor</th>
          <th>Uso CPU / RAM</th>
          <th>Tempo Ligado</th>
          <th>Último Sinal</th>
          <th style="text-align: right;">Ações</th>
        </tr>
      </thead>
      <tbody>
        ${computers.map(comp => {
          const isOnline = comp.status === 'online';
          const timeAgo = formatTimeAgo(comp.last_seen);
          return `
            <tr>
              <td>
                <span class="status-badge badge-${comp.status}">
                  <span class="status-dot"></span>
                  ${isOnline ? 'LIGADO' : 'DESLIGADO'}
                </span>
              </td>
              <td><strong>${escapeHtml(comp.name || comp.hostname)}</strong></td>
              <td><span style="font-family: monospace; font-size: 0.8rem;">${escapeHtml(comp.hostname)}</span></td>
              <td>
                <span class="ip-copy" onclick="copyToClipboard('${comp.ip}')" title="Clique para copiar">
                  ${comp.ip}
                </span>
              </td>
              <td>${escapeHtml(comp.user || 'Nenhum')}</td>
              <td><span class="dept-tag">${escapeHtml(comp.department || 'Geral')}</span></td>
              <td>${isOnline ? `CPU: ${comp.cpu_usage}% | RAM: ${comp.memory_usage}%` : '-'}</td>
              <td>${formatUptime(comp.uptime)}</td>
              <td class="time-ago" data-timestamp="${comp.last_seen || 0}">${timeAgo}</td>
              <td style="text-align: right;">
                <div class="card-actions" style="justify-content: flex-end;">
                  <button class="action-btn" onclick="sendComputerAction(${comp.id}, 'wake')" title="Ligar Computador (Wake-on-LAN)" style="color: #10b981;">⚡</button>
                  <button class="action-btn" onclick="sendComputerAction(${comp.id}, 'restart')" title="Reiniciar Computador" style="color: #60a5fa;">🔄</button>
                  <button class="action-btn" onclick="openEditPcModal(${comp.id})" title="Editar">✏️</button>
                  <button class="action-btn delete" onclick="deleteComputer(${comp.id})" title="Excluir">🗑️</button>
                </div>
              </td>
            </tr>
          `;
        }).join('')}
      </tbody>
    </table>
  `;
}

// Formatar Tempo Ligado
function formatUptime(seconds) {
  if (!seconds || seconds <= 0) return '-';
  const hours = Math.floor(seconds / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  if (hours > 24) {
    const days = Math.floor(hours / 24);
    return `${days}d ${hours % 24}h`;
  }
  if (hours > 0) return `${hours}h ${minutes}m`;
  return `${minutes} min`;
}

// Formatar Tempo Relativo
function formatTimeAgo(timestamp) {
  if (!timestamp) return 'Nunca visto';
  const now = Date.now();
  const diffSec = Math.floor((now - timestamp) / 1000);

  if (diffSec < 5) return 'Agora mesmo';
  if (diffSec < 60) return `Há ${diffSec}s`;
  const diffMin = Math.floor(diffSec / 60);
  if (diffMin < 60) return `Há ${diffMin}m`;
  const diffHours = Math.floor(diffMin / 60);
  if (diffHours < 24) return `Há ${diffHours}h`;
  const diffDays = Math.floor(diffHours / 24);
  return `Há ${diffDays}d`;
}

function updateTimeAgoLabels() {
  document.querySelectorAll('.time-ago').forEach(el => {
    const ts = parseInt(el.getAttribute('data-timestamp'), 10);
    el.textContent = formatTimeAgo(ts);
  });
}

// Configurar Eventos da Página
function setupEventListeners() {
  // Alternar Tema
  const themeBtn = document.getElementById('btn-toggle-theme');
  if (themeBtn) {
    themeBtn.addEventListener('click', () => {
      applyTheme(state.theme === 'light' ? 'dark' : 'light');
    });
  }

  // Alternar Som
  const soundBtn = document.getElementById('btn-toggle-sound');
  if (soundBtn) {
    soundBtn.addEventListener('click', () => {
      state.soundEnabled = !state.soundEnabled;
      localStorage.setItem('sound_enabled', state.soundEnabled);
      soundBtn.innerHTML = state.soundEnabled ? '🔔' : '🔕';
      soundBtn.title = state.soundEnabled ? 'Alertas Sonoros: Ligados' : 'Alertas Sonoros: Mudos';
      showToast(state.soundEnabled ? 'Alertas sonoros ativados' : 'Alertas sonoros desativados', 'info');
    });
  }

  // Abas de Filtro
  document.querySelectorAll('.filter-tab').forEach(tab => {
    tab.addEventListener('click', () => {
      document.querySelectorAll('.filter-tab').forEach(t => t.classList.remove('active'));
      tab.classList.add('active');
      state.filter = tab.getAttribute('data-filter');
      renderComputers();
    });
  });

  // Campo de Busca
  const searchInput = document.getElementById('input-search');
  if (searchInput) {
    searchInput.addEventListener('input', (e) => {
      state.search = e.target.value.trim();
      renderComputers();
    });
  }

  // Filtro de Setor
  const deptSelect = document.getElementById('select-department');
  if (deptSelect) {
    deptSelect.addEventListener('change', (e) => {
      state.department = e.target.value;
      renderComputers();
    });
  }

  // Ordenação
  const sortSelect = document.getElementById('select-sort');
  if (sortSelect) {
    sortSelect.addEventListener('change', (e) => {
      state.sortBy = e.target.value;
      renderComputers();
    });
  }

  // Alternar Cards / Tabela
  const btnGrid = document.getElementById('btn-view-grid');
  const btnTable = document.getElementById('btn-view-table');
  if (btnGrid && btnTable) {
    btnGrid.addEventListener('click', () => {
      state.viewMode = 'grid';
      btnGrid.classList.add('active');
      btnTable.classList.remove('active');
      renderComputers();
    });
    btnTable.addEventListener('click', () => {
      state.viewMode = 'table';
      btnTable.classList.add('active');
      btnGrid.classList.remove('active');
      renderComputers();
    });
  }

  // Formulário Editar Computador
  setupEditPcForm();
}

function openEditPcModal(id) {
  const comp = state.computers.find(c => c.id === id);
  if (!comp) return;

  document.getElementById('edit-pc-id').value = comp.id;
  document.getElementById('edit-pc-name').value = comp.name || comp.hostname;
  document.getElementById('edit-pc-hostname').value = comp.hostname;
  document.getElementById('edit-pc-dept').value = comp.department || 'Geral';
  document.getElementById('edit-pc-notes').value = comp.notes || '';

  openModal('modal-edit-pc');
}

function setupEditPcForm() {
  const form = document.getElementById('form-edit-pc');
  if (!form) return;

  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const id = document.getElementById('edit-pc-id').value;
    const data = {
      name: document.getElementById('edit-pc-name').value,
      department: document.getElementById('edit-pc-dept').value,
      notes: document.getElementById('edit-pc-notes').value
    };

    try {
      const res = await fetch(`/api/computers/${id}`, {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(data)
      });
      if (!res.ok) throw new Error('Falha ao atualizar dados');

      showToast('Dados do computador atualizados!', 'success');
      closeModal('modal-edit-pc');
      loadComputers();
    } catch (err) {
      showToast(err.message, 'error');
    }
  });
}

async function deleteComputer(id) {
  const comp = state.computers.find(c => c.id === id);
  const name = comp ? (comp.name || comp.hostname) : 'este computador';
  if (!confirm(`Remover ${name} do painel de monitoramento?`)) return;

  try {
    const res = await fetch(`/api/computers/${id}`, { method: 'DELETE' });
    if (!res.ok) throw new Error('Falha ao remover');
    showToast('Computador removido.', 'info');
  } catch (err) {
    showToast(err.message, 'error');
  }
}

// Ações Remotas no Computador: Ligar (Wake-on-LAN), Reiniciar, Desligar
async function sendComputerAction(id, action) {
  const comp = state.computers.find(c => String(c.id) === String(id));
  const name = comp ? (comp.name || comp.hostname) : `Computador #${id}`;

  if (action === 'restart') {
    if (typeof confirm === 'function') {
      const ok = confirm(`Deseja realmente REINICIAR o computador "${name}"?`);
      if (!ok) return;
    }
  } else if (action === 'shutdown') {
    if (typeof confirm === 'function') {
      const ok = confirm(`Deseja realmente DESLIGAR o computador "${name}"?`);
      if (!ok) return;
    }
  }

  showToast(`Enviando ordem de ${action === 'wake' ? 'ligar' : (action === 'restart' ? 'reinicialização' : 'desligamento')}...`, 'info');

  try {
    const res = await fetch(`/api/computers/${id}/action`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action })
    });
    const data = await res.json();
    if (res.ok) {
      showToast(data.message || 'Comando enviado com sucesso!', 'success');
    } else {
      showToast(data.error || 'Erro ao executar ação', 'error');
    }
  } catch (err) {
    showToast('Falha na comunicação com o servidor: ' + err.message, 'error');
  }
}

function openModal(id) {
  const el = document.getElementById(id);
  if (el) el.classList.add('open');
}

function closeModal(id) {
  const el = document.getElementById(id);
  if (el) el.classList.remove('open');
}

function showToast(message, type = 'info') {
  const container = document.getElementById('toast-container');
  if (!container) return;

  const toast = document.createElement('div');
  toast.className = 'toast';
  if (type === 'success') toast.style.borderLeftColor = '#10b981';
  if (type === 'error') toast.style.borderLeftColor = '#ef4444';

  const icon = type === 'success' ? '🟢' : (type === 'error' ? '🔴' : 'ℹ️');
  toast.innerHTML = `<span>${icon}</span> <span>${escapeHtml(message)}</span>`;

  container.appendChild(toast);
  setTimeout(() => {
    toast.style.opacity = '0';
    toast.style.transform = 'translateX(100%)';
    toast.style.transition = 'all 0.3s ease';
    setTimeout(() => toast.remove(), 300);
  }, 4000);
}

function copyToClipboard(text) {
  navigator.clipboard.writeText(text).then(() => {
    showToast(`Copiado: ${text}`, 'success');
  }).catch(() => {});
}

function setElementText(id, text) {
  const el = document.getElementById(id);
  if (el) el.textContent = text;
}

function escapeHtml(str) {
  if (!str) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#039;');
}

// ==========================================
// PADRONIZAÇÃO DE PAPEL DE PAREDE CORPORATIVO
// ==========================================

let pendingWallpaperBase64 = null;
let currentWallpaperConfig = null;

async function openWallpaperModal() {
  openModal('modal-wallpaper');
  loadWallpaperSettings();
}

async function loadWallpaperSettings() {
  try {
    const res = await fetch('/api/settings/wallpaper');
    const data = await res.json();
    currentWallpaperConfig = data;

    const toggle = document.getElementById('wp-enable-toggle');
    if (toggle) toggle.checked = !!data.enabled;

    const styleSelect = document.getElementById('wp-style-select');
    if (styleSelect) styleSelect.value = data.style || 'Fill';

    const previewImg = document.getElementById('wp-preview-img');
    if (previewImg) {
      previewImg.src = data.previewUrl ? data.previewUrl : '/download/wallpaper.jpg?v=' + Date.now();
      updateWallpaperPreviewStyle(data.style || 'Fill');
    }

    const versionBadge = document.getElementById('wp-version-badge');
    if (versionBadge) {
      versionBadge.textContent = `Versão: ${data.version || 1}`;
    }

    updateWallpaperSyncCount(data.version);
  } catch (err) {
    console.error('Erro ao carregar configurações de papel de parede:', err);
  }
}

function updateWallpaperPreviewStyle(style) {
  const previewImg = document.getElementById('wp-preview-img');
  if (!previewImg) return;
  if (style === 'Fit') {
    previewImg.style.objectFit = 'contain';
  } else if (style === 'Stretch') {
    previewImg.style.objectFit = 'fill';
  } else {
    previewImg.style.objectFit = 'cover';
  }
}

function updateWallpaperSyncCount(targetVersion) {
  const syncCountEl = document.getElementById('wp-sync-count');
  if (!syncCountEl) return;

  const total = state.computers.length;
  if (total === 0) {
    syncCountEl.textContent = 'Nenhum computador cadastrado';
    return;
  }

  const synced = state.computers.filter(c => String(c.wallpaper_synced_ver) === String(targetVersion)).length;
  const onlineCount = state.computers.filter(c => c.status === 'online').length;

  if (synced === total) {
    syncCountEl.innerHTML = `<span style="color: #10b981; font-weight: 700;">🟢 100% Sincronizado</span> (${synced} de ${total} computadores)`;
  } else {
    syncCountEl.innerHTML = `<span style="color: #f59e0b; font-weight: 700;">🟡 ${synced} de ${total} computadores sincronizados</span> (${onlineCount} ligados agora)`;
  }
}

async function saveWallpaperConfig(forceApplyAll = false) {
  try {
    const toggle = document.getElementById('wp-enable-toggle');
    const styleSelect = document.getElementById('wp-style-select');

    const payload = {
      enabled: toggle ? toggle.checked : true,
      style: styleSelect ? styleSelect.value : 'Fill',
      imageBase64: pendingWallpaperBase64,
      forceApply: forceApplyAll
    };

    const res = await fetch('/api/settings/wallpaper', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload)
    });

    const data = await res.json();
    if (res.ok) {
      pendingWallpaperBase64 = null;
      currentWallpaperConfig = data.settings;
      showToast(forceApplyAll ? '🚀 Ordem de aplicação de papel de parede enviada para todos os PCs!' : 'Configurações de papel de parede salvas!', 'success');
      loadWallpaperSettings();
    } else {
      showToast(data.error || 'Erro ao salvar configuração', 'error');
    }
  } catch (err) {
    showToast('Falha na comunicação: ' + err.message, 'error');
  }
}

// Configurar ouvintes específicos do Wallpaper quando a página carregar
document.addEventListener('DOMContentLoaded', () => {
  const styleSelect = document.getElementById('wp-style-select');
  if (styleSelect) {
    styleSelect.addEventListener('change', (e) => {
      updateWallpaperPreviewStyle(e.target.value);
    });
  }

  const fileInput = document.getElementById('wp-file-input');
  if (fileInput) {
    fileInput.addEventListener('change', (e) => {
      const file = e.target.files[0];
      if (!file) return;

      if (!file.type.match('image.*')) {
        showToast('Por favor selecione um arquivo de imagem (JPG, PNG ou WEBP)', 'error');
        return;
      }

      const reader = new FileReader();
      reader.onload = (event) => {
        pendingWallpaperBase64 = event.target.result;
        const previewImg = document.getElementById('wp-preview-img');
        if (previewImg) previewImg.src = pendingWallpaperBase64;
        showToast('Nova imagem carregada no monitor! Clique em Salvar ou Aplicar.', 'info');
      };
      reader.readAsDataURL(file);
    });
  }

  const btnSave = document.getElementById('btn-save-wp-settings');
  if (btnSave) {
    btnSave.addEventListener('click', async () => {
      await saveWallpaperConfig(false);
    });
  }

  const btnApplyAll = document.getElementById('btn-apply-all-wp');
  if (btnApplyAll) {
    btnApplyAll.addEventListener('click', async () => {
      await saveWallpaperConfig(true);
    });
  }
});

