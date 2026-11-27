/**
 * ==============================================================
 * ON-PC - SCRIPT DO TOTEM / MODO TV
 * Otimizado para Desempenho Contínuo (24/7) e Baixo Consumo de CPU
 * Inclui Detalhes de Hardware ao Passar o Mouse (Popover)
 * ==============================================================
 */

const state = {
  computers: new Map(), // hostname -> computer object
  stats: { total: 0, online: 0, offline: 0 },
  density: localStorage.getItem('tv_density') || 'normal', // 'dense', 'normal', 'large'
  soundEnabled: localStorage.getItem('tv_sound') === 'true',
  wakeLock: null,
  socket: null,
  idleTimer: null,
  currentHoverId: null,
  isPinned: false,
  pendingAction: null
};

// Efeitos sonoros opcionais
const soundOnline = new Audio('data:audio/wav;base64,UklGRnoGAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQoGAACBhYqFbF1fdJivrJBhNjVgodDbqWE1KTqP3/S1YDYnOo3e9bRgNig7jN71tWA2KTqN3vW0YTYpOoze9bRgNik6jd71tGA2KTqN3vW0YTYp');
const soundOffline = new Audio('data:audio/wav;base64,UklGRnoGAABXQVZFZm10IBAAAAABAAEAQB8AAEAfAAABAAgAZGF0YQoGAACBhYqFbF1fdJivrJBhNjVgodDbqWE1KTqP3/S1YDYnOo3e9bRgNig7jN71tWA2KTqN3vW0YTYpOoze9bRgNik6jd71tGA2KTqN3vW0YTYp');

document.addEventListener('DOMContentLoaded', () => {
  setDensity(state.density);
  updateSoundButton();
  startClock();
  initSocket();
  loadInitialData();
  setupEventListeners();
  setupPopoverListeners();
  requestWakeLock();
});

// ==============================================================
// RELÓGIO DIGITAL & DATA EM TEMPO REAL
// ==============================================================
function startClock() {
  const timeEl = document.getElementById('tv-clock-time');
  const dateEl = document.getElementById('tv-clock-date');

  function tick() {
    const now = new Date();
    
    // Formato Hora: HH:MM:SS
    const h = String(now.getHours()).padStart(2, '0');
    const m = String(now.getMinutes()).padStart(2, '0');
    const s = String(now.getSeconds()).padStart(2, '0');
    if (timeEl) timeEl.textContent = `${h}:${m}:${s}`;

    // Formato Data: Quinta-feira, 22 de Outubro
    if (dateEl) {
      const options = { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' };
      dateEl.textContent = now.toLocaleDateString('pt-BR', options);
    }
  }

  tick();
  setInterval(tick, 1000);
}

// ==============================================================
// CONEXÃO WEBSOCKET COM SOCKET.IO
// ==============================================================
function initSocket() {
  const dot = document.getElementById('tv-conn-dot');
  const text = document.getElementById('tv-conn-text');

  if (typeof io === 'undefined') {
    console.warn('[TV] Socket.io não encontrado, usando apenas polling HTTP.');
    return;
  }

  state.socket = io({
    reconnection: true,
    reconnectionDelay: 2000,
    reconnectionAttempts: Infinity
  });

  state.socket.on('connect', () => {
    if (dot) dot.classList.remove('disconnected');
    if (text) text.textContent = 'Tempo Real Ativo';
  });

  state.socket.on('disconnect', () => {
    if (dot) dot.classList.add('disconnected');
    if (text) text.textContent = 'Reconectando...';
  });

  // Atualização instantânea quando um micro envia heartbeat ou cai
  state.socket.on('computer_updated', (comp) => {
    handleSingleComputerUpdate(comp);
  });

  state.socket.on('stats_updated', (stats) => {
    updateStats(stats);
  });

  // Failsafe Polling a cada 8 segundos (garante que nada trave na TV)
  setInterval(loadInitialData, 8000);
}

// ==============================================================
// CARREGAR DADOS DO SERVIDOR
// ==============================================================
async function loadInitialData() {
  try {
    const res = await fetch('/api/computers');
    if (!res.ok) throw new Error('Falha HTTP');
    const data = await res.json();

    const currentList = data.computers || [];
    renderAllComputers(currentList);
    updateStats(data.stats || { total: currentList.length });
  } catch (err) {
    console.error('[TV] Erro ao carregar computadores:', err.message);
  }
}

// ==============================================================
// RENDERIZAÇÃO DA GRADE (DOM CACHING EFICIENTE)
// ==============================================================
function renderAllComputers(computers) {
  const grid = document.getElementById('tv-grid');
  if (!grid) return;

  // Ordenar: Online primeiro, depois ordem alfabética de nome
  computers.sort((a, b) => {
    if (a.status !== b.status) {
      return a.status === 'online' ? -1 : 1;
    }
    const nameA = (a.name || a.hostname).toUpperCase();
    const nameB = (b.name || b.hostname).toUpperCase();
    return nameA.localeCompare(nameB);
  });

  // Identificar se a estrutura mudou ou apenas propriedades
  const incomingIds = new Set(computers.map(c => String(c.id)));
  
  // Remove cards que não existem mais
  for (const [key, existing] of state.computers.entries()) {
    if (!incomingIds.has(String(existing.id))) {
      const card = document.getElementById(`pc-card-${existing.id}`);
      if (card) card.remove();
      state.computers.delete(key);
    }
  }

  // Renderiza ou atualiza cards
  computers.forEach(comp => {
    const key = String(comp.id);
    const existing = state.computers.get(key);

    if (!existing) {
      // Criar novo card
      const card = createCardElement(comp);
      grid.appendChild(card);
      state.computers.set(key, comp);
    } else {
      // Atualizar card existente
      updateCardElement(comp);
      state.computers.set(key, comp);
    }
  });

  // Reordenar no DOM mantendo nós existentes
  computers.forEach(comp => {
    const card = document.getElementById(`pc-card-${comp.id}`);
    if (card && card.parentNode === grid) {
      grid.appendChild(card);
    }
  });
}

// Criação do elemento Card (com gráfico de Monitor Aceso ou Apagado)
function createCardElement(comp) {
  const isOnline = comp.status === 'online';
  const name = comp.name || comp.hostname;

  const card = document.createElement('div');
  card.className = `pc-card ${isOnline ? 'is-online' : 'is-offline'}`;
  card.id = `pc-card-${comp.id}`;
  card.setAttribute('data-id', comp.id);

  card.innerHTML = `
    <div class="pc-glow-light"></div>

    <div class="pc-monitor-wrapper">
      <div class="pc-monitor-screen">
        <div class="pc-screen-content">
          <svg class="pc-pulse-wave" viewBox="0 0 40 20">
            <path d="M 0 10 L 12 10 L 16 3 L 22 17 L 26 8 L 30 10 L 40 10" />
          </svg>
          <span class="pc-screen-state-text">${isOnline ? 'ON' : 'OFF'}</span>
        </div>
        <div class="pc-power-led"></div>
      </div>
      <div class="pc-monitor-stand"></div>
      <div class="pc-monitor-base"></div>
    </div>

    <div class="pc-info-wrapper">
      <div class="pc-name" id="pc-name-${comp.id}">${escapeHtml(name)}</div>
      <div class="pc-sub">
        <span class="pc-status-dot"></span>
        <span class="pc-ip">${comp.ip}</span>
      </div>
    </div>
  `;

  return card;
}

// Atualização pontual do Card no DOM (Zero lag)
function updateCardElement(comp) {
  const card = document.getElementById(`pc-card-${comp.id}`);
  if (!card) return;

  const isOnline = comp.status === 'online';
  const wasOnline = card.classList.contains('is-online');

  // Atualiza classes visuais
  if (isOnline !== wasOnline) {
    card.classList.toggle('is-online', isOnline);
    card.classList.toggle('is-offline', !isOnline);

    const stateText = card.querySelector('.pc-screen-state-text');
    if (stateText) stateText.textContent = isOnline ? 'ON' : 'OFF';

    // Alerta sonoro e notificação flutuante se o estado mudou
    if (state.soundEnabled) {
      if (isOnline) soundOnline.play().catch(() => {});
      else soundOffline.play().catch(() => {});
    }

    showToast(comp.name || comp.hostname, isOnline);
  }

  // Atualiza nome e IP
  const nameEl = document.getElementById(`pc-name-${comp.id}`);
  if (nameEl) nameEl.textContent = comp.name || comp.hostname;

  const ipEl = card.querySelector('.pc-ip');
  if (ipEl) ipEl.textContent = comp.ip;

  // Se este card estiver sendo visualizado no Popover neste exato momento, atualiza ao vivo
  if (state.currentHoverId === String(comp.id)) {
    showPopover(comp.id, card);
  }
}

// Atualização quando chega mensagem via WebSocket
function handleSingleComputerUpdate(comp) {
  const key = String(comp.id);
  const existing = state.computers.get(key);

  if (!existing) {
    loadInitialData(); // Novo computador, faz recarga completa
  } else {
    updateCardElement(comp);
    state.computers.set(key, comp);
  }
}

// ==============================================================
// CONTADORES DA BARRA SUPERIOR
// ==============================================================
function updateStats(stats) {
  state.stats = stats;
  const totalEl = document.getElementById('tv-stat-total');
  const onlineEl = document.getElementById('tv-stat-online');
  const offlineEl = document.getElementById('tv-stat-offline');

  if (totalEl) totalEl.textContent = `${stats.total || 0} Total`;
  if (onlineEl) onlineEl.textContent = `${stats.online || 0} Ligados`;
  if (offlineEl) offlineEl.textContent = `${stats.offline || 0} Desligados`;
}

// ==============================================================
// NOTIFICAÇÃO FLUTUANTE (TOAST NA TV)
// ==============================================================
let toastTimer = null;
function showToast(pcName, isOnline) {
  const toast = document.getElementById('tv-toast');
  if (!toast) return;

  clearTimeout(toastTimer);
  toast.className = `tv-toast-alert show ${isOnline ? 'is-online' : 'is-offline'}`;
  toast.innerHTML = isOnline 
    ? `<span>🟢</span> <div><strong>${escapeHtml(pcName)}</strong> conectou e está ligado</div>`
    : `<span>🔴</span> <div><strong>${escapeHtml(pcName)}</strong> desconectou ou desligou</div>`;

  toastTimer = setTimeout(() => {
    toast.classList.remove('show');
  }, 4000);
}

function showActionToast(message, isSuccess = true) {
  const toast = document.getElementById('tv-toast');
  if (!toast) return;

  clearTimeout(toastTimer);
  toast.className = `tv-toast-alert show ${isSuccess ? 'is-online' : 'is-offline'}`;
  toast.innerHTML = `<span>${isSuccess ? '⚡' : '⚠️'}</span> <div>${escapeHtml(message)}</div>`;

  toastTimer = setTimeout(() => {
    toast.classList.remove('show');
  }, 4500);
}

// ==============================================================
// POPOVER FLUTUANTE DE DETALHES DE HARDWARE (AO PASSAR O MOUSE / CLIQUE)
// ==============================================================
function formatUptime(seconds) {
  if (!seconds || seconds <= 0) return 'Recente';
  const d = Math.floor(seconds / 86400);
  const h = Math.floor((seconds % 86400) / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  if (d > 0) return `${d}d ${h}h ${m}m`;
  if (h > 0) return `${h}h ${m}m`;
  return `${m}m`;
}

function formatTimeAgo(timestampMs) {
  if (!timestampMs) return 'desconhecido';
  const diffSec = Math.max(0, Math.round((Date.now() - timestampMs) / 1000));
  if (diffSec < 60) return `há ${diffSec}s`;
  const min = Math.round(diffSec / 60);
  if (min < 60) return `há ${min}m`;
  const hr = Math.round(min / 60);
  return `há ${hr}h`;
}

function showPopover(compId, targetElement, pin = false) {
  const popover = document.getElementById('tv-popover');
  if (!popover) return;
  const comp = state.computers.get(String(compId));
  if (!comp) return;

  cancelHidePopover();
  state.currentHoverId = String(compId);
  if (pin) {
    state.isPinned = true;
  }

  popover.setAttribute('data-comp-id', String(compId));
  const isOnline = comp.status === 'online';

  // Configurar classes de estado
  popover.className = `tv-popover show ${isOnline ? 'is-online' : 'is-offline'} ${state.isPinned ? 'is-pinned' : ''}`;

  // Nome e cabeçalho
  document.getElementById('pop-name').textContent = comp.name || comp.hostname;
  const badge = document.getElementById('pop-status');
  badge.className = `popover-badge ${isOnline ? 'online' : 'offline'}`;
  badge.textContent = isOnline ? 'LIGADO' : 'DESLIGADO';

  document.getElementById('pop-sub').textContent = `IP: ${comp.ip} • Usuário: ${comp.user || 'Nenhum'}`;

  // Processador (CPU)
  const cpu = isOnline ? Number(comp.cpu_usage || 0) : 0;
  const cpuEl = document.getElementById('pop-cpu');
  const cpuBar = document.getElementById('pop-cpu-bar');
  cpuEl.textContent = isOnline ? `${cpu}%` : 'Desligado';
  cpuBar.style.width = isOnline ? `${Math.min(100, Math.max(3, cpu))}%` : '0%';
  cpuBar.className = 'metric-bar-fill bar-cpu';
  if (cpu >= 85) cpuBar.classList.add('crit');
  else if (cpu >= 60) cpuBar.classList.add('warn');

  // Memória RAM
  const ram = isOnline ? Number(comp.memory_usage || 0) : 0;
  const ramEl = document.getElementById('pop-ram');
  const ramBar = document.getElementById('pop-ram-bar');
  ramEl.textContent = isOnline ? `${ram}%` : 'Desligado';
  ramBar.style.width = isOnline ? `${Math.min(100, Math.max(3, ram))}%` : '0%';

  // Armazenamento (HD C:)
  const disk = isOnline ? Number(comp.disk_usage || 0) : 0;
  const diskEl = document.getElementById('pop-disk');
  const diskBar = document.getElementById('pop-disk-bar');
  const diskFree = document.getElementById('pop-disk-free');

  if (isOnline) {
    if (comp.disk_usage !== undefined && comp.disk_usage > 0) {
      diskEl.textContent = `${disk}%`;
      diskBar.style.width = `${Math.min(100, Math.max(3, disk))}%`;
      diskFree.textContent = comp.disk_free || 'Disco local (C:)';
    } else {
      diskEl.textContent = 'Monitorando...';
      diskBar.style.width = '35%';
      diskFree.textContent = 'Disco local (C:)';
    }
  } else {
    diskEl.textContent = 'Desligado';
    diskBar.style.width = '0%';
    diskFree.textContent = comp.disk_free ? `Último: ${comp.disk_free}` : '';
  }

  // Temperatura
  const tempEl = document.getElementById('pop-temp');
  tempEl.className = 'mini-val';
  if (isOnline) {
    if (comp.temperature !== undefined && comp.temperature !== null) {
      const t = Number(comp.temperature);
      tempEl.textContent = `${t} °C`;
      if (t >= 75) tempEl.classList.add('temp-hot');
      else if (t >= 60) tempEl.classList.add('temp-warm');
      else tempEl.classList.add('temp-good');
    } else {
      tempEl.textContent = 'Normal';
      tempEl.classList.add('temp-good');
    }
  } else {
    tempEl.textContent = 'Desligado';
  }

  // Uptime / Tempo Ligado
  const uptimeEl = document.getElementById('pop-uptime');
  if (isOnline) {
    uptimeEl.textContent = formatUptime(comp.uptime);
  } else {
    uptimeEl.textContent = formatTimeAgo(comp.last_seen);
  }

  // Rodapé
  const footerEl = document.getElementById('pop-footer');
  footerEl.textContent = `Último sinal recebido: ${formatTimeAgo(comp.last_seen)}`;

  // Posicionamento inteligente na tela
  positionPopover(targetElement, popover);
}

function positionPopover(target, popover) {
  const rect = target.getBoundingClientRect();
  const popWidth = popover.offsetWidth || 300;
  const popHeight = popover.offsetHeight || 320;

  // Tenta posicionar à direita
  let left = rect.right + 14;
  if (left + popWidth > window.innerWidth - 12) {
    // Se passar da borda direita, posiciona à esquerda
    left = rect.left - popWidth - 14;
  }
  // Se ainda estiver fora da tela à esquerda, centraliza horizontalmente
  if (left < 12) {
    left = Math.max(12, rect.left + (rect.width / 2) - (popWidth / 2));
  }

  // Alinhamento vertical centralizado com o card
  let top = rect.top + (rect.height / 2) - (popHeight / 2);
  top = Math.max(12, Math.min(window.innerHeight - popHeight - 12, top));

  popover.style.left = `${Math.round(left)}px`;
  popover.style.top = `${Math.round(top)}px`;
}

let popoverHideTimer = null;

function hidePopover(force = false) {
  if (state.isPinned && !force) return;

  cancelHidePopover();
  popoverHideTimer = setTimeout(() => {
    if (state.isPinned && !force) return;
    state.currentHoverId = null;
    const popover = document.getElementById('tv-popover');
    if (popover) {
      popover.classList.remove('show', 'is-pinned');
    }
  }, 350);
}

function cancelHidePopover() {
  if (popoverHideTimer) {
    clearTimeout(popoverHideTimer);
    popoverHideTimer = null;
  }
}

function unpinAndHidePopover() {
  state.isPinned = false;
  state.currentHoverId = null;
  const popover = document.getElementById('tv-popover');
  if (popover) {
    popover.classList.remove('show', 'is-pinned');
  }
}

// ==============================================================
// MODAL DE CONFIRMAÇÃO SEGURO (NÃO BLOQUEADO POR NAVEGADOR)
// ==============================================================
function openConfirmModal(action, comp) {
  state.pendingAction = { action, comp };
  const modal = document.getElementById('tv-confirm-modal');
  const title = document.getElementById('tv-modal-title');
  const msg = document.getElementById('tv-modal-msg');
  const icon = document.getElementById('tv-modal-icon');
  const btnConfirm = document.getElementById('tv-modal-btn-confirm');

  const pcName = comp.name || comp.hostname;

  if (action === 'restart') {
    if (icon) icon.textContent = '🔄';
    if (title) title.textContent = 'Reiniciar Computador';
    if (msg) msg.innerHTML = `Deseja realmente <strong>REINICIAR</strong> a máquina <strong>${escapeHtml(pcName)}</strong> (${comp.ip})?<br><span style="color: #64748b; font-size: 12px; margin-top: 6px; display: inline-block;">O comando será executado imediatamente no Windows da máquina.</span>`;
    if (btnConfirm) {
      btnConfirm.textContent = 'Sim, Reiniciar Agora';
      btnConfirm.style.background = '#2563eb';
    }
  } else if (action === 'wake') {
    if (icon) icon.textContent = '⚡';
    if (title) title.textContent = 'Ligar Computador (Wake-on-LAN)';
    if (msg) msg.innerHTML = `Deseja transmitir sinal Wake-on-LAN para <strong>${escapeHtml(pcName)}</strong>?<br><span style="color: #64748b; font-size: 12px; margin-top: 6px; display: inline-block;">MAC Alvo: ${comp.mac || 'Automático'}</span>`;
    if (btnConfirm) {
      btnConfirm.textContent = 'Sim, Ligar Agora';
      btnConfirm.style.background = '#059669';
    }
  }

  if (modal) modal.classList.add('show');
}

function closeConfirmModal() {
  state.pendingAction = null;
  const modal = document.getElementById('tv-confirm-modal');
  if (modal) modal.classList.remove('show');
}

async function confirmModalAction() {
  if (!state.pendingAction) return;
  const { action, comp } = state.pendingAction;
  closeConfirmModal();
  await executeComputerAction(action, comp);
}

// Execução real da ação via API HTTP
async function executeComputerAction(action, comp) {
  if (!comp) return;
  const pcName = comp.name || comp.hostname;
  const actionLabel = action === 'wake' ? 'ligar (Wake-on-LAN)' : 'reiniciar';
  showActionToast(`Enviando ordem para ${actionLabel} ${pcName}...`, true);

  try {
    const res = await fetch(`/api/computers/${comp.id}/action`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action })
    });
    const data = await res.json();
    if (res.ok) {
      showActionToast(data.message || `Ordem transmitida para ${pcName}!`, true);
    } else {
      showActionToast(data.error || 'Erro ao executar ação', false);
    }
  } catch (err) {
    showActionToast('Falha na comunicação: ' + err.message, false);
  }
}

// Disparo de Ação a partir do Popover (Ligar ou Reiniciar)
function triggerPopoverAction(action) {
  const popover = document.getElementById('tv-popover');
  const compId = popover ? (popover.getAttribute('data-comp-id') || state.currentHoverId) : state.currentHoverId;
  if (!compId) return;
  const comp = state.computers.get(String(compId));
  if (!comp) return;

  if (action === 'wake') {
    // Para Ligar (Wake-on-LAN), dispara imediatamente para máxima agilidade
    executeComputerAction('wake', comp);
  } else if (action === 'restart') {
    // Para Reiniciar, solicita confirmação via modal in-page seguro
    openConfirmModal('restart', comp);
  }
}

// Tornar métodos disponíveis para chamadas inline HTML onclick
window.triggerPopoverAction = triggerPopoverAction;
window.unpinAndHidePopover = unpinAndHidePopover;
window.openConfirmModal = openConfirmModal;
window.closeConfirmModal = closeConfirmModal;
window.confirmModalAction = confirmModalAction;
window.executeComputerAction = executeComputerAction;

function setupPopoverListeners() {
  const grid = document.getElementById('tv-grid');
  const popover = document.getElementById('tv-popover');
  const modal = document.getElementById('tv-confirm-modal');
  if (!grid) return;

  // Ao passar o mouse sobre o Card
  grid.addEventListener('mouseover', (e) => {
    if (state.isPinned) return; // Se estiver fixado, mantém
    const card = e.target.closest('.pc-card');
    if (card) {
      cancelHidePopover();
      const id = card.getAttribute('data-id') || card.id.replace('pc-card-', '');
      showPopover(id, card, false);
    }
  });

  // Ao retirar o mouse do Card
  grid.addEventListener('mouseout', (e) => {
    if (state.isPinned) return;
    const card = e.target.closest('.pc-card');
    if (card) {
      hidePopover();
    }
  });

  if (popover) {
    popover.addEventListener('mouseenter', cancelHidePopover);
    popover.addEventListener('mouseleave', () => {
      if (!state.isPinned) hidePopover();
    });

    // Botão Fechar no Popover
    const btnClose = document.getElementById('pop-close');
    if (btnClose) {
      btnClose.addEventListener('click', (e) => {
        e.stopPropagation();
        unpinAndHidePopover();
      });
    }

    // Botão Ligar PC
    const btnWake = document.getElementById('pop-act-wake');
    if (btnWake) {
      btnWake.addEventListener('click', (e) => {
        e.stopPropagation();
        triggerPopoverAction('wake');
      });
    }

    // Botão Reiniciar
    const btnRestart = document.getElementById('pop-act-restart');
    if (btnRestart) {
      btnRestart.addEventListener('click', (e) => {
        e.stopPropagation();
        triggerPopoverAction('restart');
      });
    }
  }

  // Ao clicar em um Card: Fixa (Pin) o painel aberto para facilitar o clique dos botões
  grid.addEventListener('click', (e) => {
    const card = e.target.closest('.pc-card');
    if (card) {
      cancelHidePopover();
      const id = card.getAttribute('data-id') || card.id.replace('pc-card-', '');
      if (state.isPinned && state.currentHoverId === id) {
        unpinAndHidePopover();
      } else {
        showPopover(id, card, true);
      }
    }
  });

  // Modal de Confirmação Listeners
  if (modal) {
    const btnCancel = document.getElementById('tv-modal-btn-cancel');
    if (btnCancel) btnCancel.addEventListener('click', closeConfirmModal);

    const btnConfirm = document.getElementById('tv-modal-btn-confirm');
    if (btnConfirm) btnConfirm.addEventListener('click', confirmModalAction);

    modal.addEventListener('click', (e) => {
      if (e.target === modal) closeConfirmModal();
    });
  }

  // Tecla ESC fecha modal ou desfixa popover
  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      closeConfirmModal();
      unpinAndHidePopover();
    }
  });

  // Ocultar ao rolar ou clicar fora (quando não estiver interagindo com o popover ou modal)
  window.addEventListener('scroll', () => {
    if (!state.isPinned) hidePopover();
  }, { passive: true });

  document.addEventListener('click', (e) => {
    if (!e.target.closest('.pc-card') && !e.target.closest('#tv-popover') && !e.target.closest('#tv-confirm-modal')) {
      unpinAndHidePopover();
    }
  });
}

// ==============================================================
// CONTROLES DE DENSIDADE (PEQUENO, NORMAL, GRANDE)
// ==============================================================
function setDensity(mode) {
  state.density = mode;
  localStorage.setItem('tv_density', mode);

  document.body.classList.remove('density-dense', 'density-normal', 'density-large');
  document.body.classList.add(`density-${mode}`);

  // Atualizar botões
  document.querySelectorAll('[data-density]').forEach(btn => {
    btn.classList.toggle('active', btn.getAttribute('data-density') === mode);
  });
}

// ==============================================================
// MODO TELA CHEIA (FULLSCREEN) & AUTO-HIDE CONTROLS
// ==============================================================
function toggleFullscreen() {
  if (!document.fullscreenElement) {
    document.documentElement.requestFullscreen().catch((err) => {
      console.warn('Erro ao entrar em tela cheia:', err.message);
    });
  } else {
    if (document.exitFullscreen) {
      document.exitFullscreen();
    }
  }
}

function updateFullscreenButton() {
  const btn = document.getElementById('btn-fullscreen');
  if (!btn) return;
  if (document.fullscreenElement) {
    btn.innerHTML = '<span>🗗</span> Sair da Tela Cheia';
  } else {
    btn.innerHTML = '<span>⛶</span> Tela Cheia';
  }
}

// Escurecer controles do cabeçalho quando o mouse estiver inativo (estilo TV)
function resetIdleTimer() {
  document.body.classList.remove('fullscreen-idle');
  clearTimeout(state.idleTimer);
  state.idleTimer = setTimeout(() => {
    if (document.fullscreenElement) {
      document.body.classList.add('fullscreen-idle');
    }
  }, 4000);
}

// ==============================================================
// IMPEDIR SUSPENSÃO DA TV (SCREEN WAKE LOCK API)
// ==============================================================
async function requestWakeLock() {
  try {
    if ('wakeLock' in navigator) {
      state.wakeLock = await navigator.wakeLock.request('screen');
      console.log('[TV] WakeLock ativado: A TV não suspenderá a tela.');

      document.addEventListener('visibilitychange', async () => {
        if (state.wakeLock !== null && document.visibilityState === 'visible') {
          state.wakeLock = await navigator.wakeLock.request('screen');
        }
      });
    }
  } catch (err) {
    // Alguns navegadores antigos não suportam WakeLock silenciosamente
  }
}

// ==============================================================
// CONTROLE DE SOM
// ==============================================================
function toggleSound() {
  state.soundEnabled = !state.soundEnabled;
  localStorage.setItem('tv_sound', state.soundEnabled);
  updateSoundButton();
}

function updateSoundButton() {
  const btn = document.getElementById('btn-toggle-sound');
  if (btn) {
    btn.innerHTML = state.soundEnabled ? '🔔' : '🔕';
    btn.title = state.soundEnabled ? 'Alertas sonoros ativados' : 'Alertas sonoros desativados';
  }
}

// ==============================================================
// EVENT LISTENERS GERAIS
// ==============================================================
function setupEventListeners() {
  // Tela cheia
  const btnFs = document.getElementById('btn-fullscreen');
  if (btnFs) btnFs.addEventListener('click', toggleFullscreen);
  document.addEventListener('fullscreenchange', updateFullscreenButton);

  // Som
  const btnSound = document.getElementById('btn-toggle-sound');
  if (btnSound) btnSound.addEventListener('click', toggleSound);

  // Densidade
  document.querySelectorAll('[data-density]').forEach(btn => {
    btn.addEventListener('click', () => {
      setDensity(btn.getAttribute('data-density'));
    });
  });

  // Movimento do mouse na tela cheia
  document.addEventListener('mousemove', resetIdleTimer);
  document.addEventListener('keydown', resetIdleTimer);
}

function escapeHtml(str) {
  if (!str) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}
