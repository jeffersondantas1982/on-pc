/**
 * Configuração de Rede / Porta / Descoberta de agentes
 */
(function () {
  var current = null;

  function el(id) { return document.getElementById(id); }

  function fmtTime(ts) {
    if (!ts) return 'nunca';
    var d = new Date(ts);
    return d.toLocaleTimeString('pt-BR');
  }

  function renderInfo() {
    if (!current) return;
    var info = el('net-info');
    var html = '' +
      '<div>🌐 <strong>Painel em uso:</strong> http://' + current.effectiveIp + ':' + current.runningPort + '</div>' +
      '<div>📢 <strong>Descoberta UDP:</strong> porta ' + current.discoveryPort + ' (servidor) e ' + current.agentPort + ' (agentes)</div>' +
      '<div>🕒 <strong>Última procura de agentes:</strong> ' + (current.lastAnnounce
        ? fmtTime(current.lastAnnounce.at) + ' — ' + current.lastAnnounce.targets + ' endereço(s)' + (current.lastAnnounce.range ? ' (' + current.lastAnnounce.range + ')' : '')
        : 'nunca') + '</div>' +
      '<div style="margin-top:0.4rem;">💡 Antes de mudar o servidor de rede, deixe os agentes se atualizarem (automático a cada ~7 min) ' +
      'para que todos tenham a descoberta automática.</div>';
    info.innerHTML = html;

    var warn = el('net-port-warning');
    if (current.portFromEnv) {
      warn.style.display = 'block';
      warn.textContent = '⚠️ A porta está sendo definida pela variável de ambiente PORT (' + current.runningPort + '). Remova-a para trocar a porta pelo painel.';
    } else {
      warn.style.display = 'none';
    }

    renderMigration();
  }

  function renderMigration(live) {
    var box = el('net-migrate-status');
    var stopBtn = el('btn-net-migrate-stop');
    var input = el('net-migrate-url');
    if (!box) return;
    var migrateTo = live ? live.migrateTo : (current && current.migrateTo);
    var count = live ? live.count : ((current && current.migratedCount) || 0);
    if (migrateTo) {
      if (input && !input.value) input.value = migrateTo;
      box.style.display = 'block';
      box.innerHTML = '🚚 <strong>Migração ativa para ' + escapeHtml(migrateTo) + '</strong> — ' +
        '<strong>' + count + '</strong> computador(es) já redirecionado(s).' +
        (live && live.lastHost ? ' (Último: ' + escapeHtml(live.lastHost) + ')' : '') +
        '<div style="font-size:0.75rem;color:var(--text-muted);margin-top:0.25rem;">Deixe este servidor antigo rodando até que todos os micros apareçam online no novo servidor.</div>';
      if (stopBtn) stopBtn.style.display = 'inline-flex';
    } else {
      box.style.display = 'none';
      if (stopBtn) stopBtn.style.display = 'none';
    }
  }

  function fillForm(data) {
    current = data;
    el('net-port').value = data.port;
    el('net-range-start').value = data.rangeStart || '';
    el('net-range-end').value = data.rangeEnd || '';
    el('net-auto-announce').checked = data.autoAnnounce !== false;
    var adoptEl = el('net-adopt-agents');
    if (adoptEl) adoptEl.checked = data.adoptAgents !== false;
    var migInput = el('net-migrate-url');
    if (migInput) migInput.value = data.migrateTo || '';

    var sel = el('net-server-ip');
    var opts = ['<option value="">Automático (' + escapeHtml(data.effectiveIp) + ')</option>'];
    var found = !data.serverIp;
    (data.interfaces || []).forEach(function (i) {
      if (i.address === data.serverIp) found = true;
      opts.push('<option value="' + i.address + '">' + i.address + '/' + i.prefix + ' — ' + escapeHtml(i.name) + '</option>');
    });
    if (!found) {
      opts.push('<option value="' + escapeHtml(data.serverIp) + '">' + escapeHtml(data.serverIp) + ' (não encontrado nesta máquina)</option>');
    }
    sel.innerHTML = opts.join('');
    sel.value = data.serverIp || '';
    renderInfo();
  }

  async function load() {
    var res = await fetch('/api/settings/network');
    var data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Falha ao carregar configurações');
    fillForm(data);
    applyScanDefaults(data);
    return data;
  }

  // Pré-preenche a varredura de rede com a faixa configurada
  function applyScanDefaults(data) {
    var s = el('scan-start');
    var e = el('scan-end');
    var range = (data.rangeStart && data.rangeEnd)
      ? { start: data.rangeStart, end: data.rangeEnd }
      : data.suggestedRange;
    if (s && e && range && range.start) {
      s.value = range.start;
      e.value = range.end;
      s.placeholder = range.start;
      e.placeholder = range.end;
    }
  }

  window.openNetworkModal = async function () {
    openModal('modal-network');
    try {
      await load();
    } catch (err) {
      showToast(err.message, 'error');
    }
  };

  function suggest() {
    if (!current) return;
    var ip = el('net-server-ip').value || current.effectiveIp;
    var iface = (current.interfaces || []).find(function (i) { return i.address === ip; });
    var range = current.suggestedRange;
    if (iface) {
      var parts = iface.address.split('.');
      if (iface.prefix >= 22 && iface.prefix <= 30) {
        range = rangeFromIface(iface);
      } else {
        range = { start: parts.slice(0, 3).join('.') + '.1', end: parts.slice(0, 3).join('.') + '.254' };
      }
    }
    if (range && range.start) {
      el('net-range-start').value = range.start;
      el('net-range-end').value = range.end;
    }
  }

  function ipToNum(ip) {
    var p = ip.split('.').map(Number);
    return ((p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]) >>> 0;
  }
  function numToIp(n) {
    return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255].join('.');
  }
  function rangeFromIface(iface) {
    return { start: numToIp(ipToNum(iface.network) + 1), end: numToIp(ipToNum(iface.broadcast) - 1) };
  }

  async function save(e) {
    e.preventDefault();
    var btn = el('btn-net-save');
    btn.disabled = true;
    try {
      var payload = {
        port: Number(el('net-port').value),
        serverIp: el('net-server-ip').value,
        rangeStart: el('net-range-start').value.trim(),
        rangeEnd: el('net-range-end').value.trim(),
        autoAnnounce: el('net-auto-announce').checked,
        adoptAgents: el('net-adopt-agents') ? el('net-adopt-agents').checked : true
      };
      var res = await fetch('/api/settings/network', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload)
      });
      var data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Falha ao salvar');

      if (data.restarting) {
        showToast('Servidor reiniciando na porta ' + payload.port + '. Redirecionando...', 'success');
        el('net-info').innerHTML = '🔄 Reiniciando o servidor na nova porta. Você será redirecionado para <strong>' +
          escapeHtml(data.newUrl) + '</strong>. Os agentes vão encontrar o servidor automaticamente.';
        var target = window.location.protocol + '//' + window.location.hostname + ':' + payload.port + '/';
        waitAndRedirect(target, 0);
        return;
      }

      fillForm(data.settings);
      applyScanDefaults(data.settings);
      var msg = 'Configurações de rede salvas!';
      if (data.announce) msg += ' Agentes avisados em ' + data.announce.targets + ' endereço(s).';
      showToast(msg, 'success');
      fetchServerInfo();
    } catch (err) {
      showToast(err.message, 'error');
    } finally {
      btn.disabled = false;
    }
  }

  // Aguarda o servidor subir na nova porta e redireciona
  function waitAndRedirect(url, attempt) {
    setTimeout(function () {
      fetch(url + 'api/server-info', { mode: 'no-cors', cache: 'no-store' })
        .then(function () { window.location.href = url; })
        .catch(function () {
          if (attempt < 20) waitAndRedirect(url, attempt + 1);
          else window.location.href = url;
        });
    }, 1500);
  }

  async function announceNow() {
    var btn = el('btn-net-announce');
    btn.disabled = true;
    try {
      var body = {};
      var s = el('net-range-start').value.trim();
      var e = el('net-range-end').value.trim();
      if (s && e) { body.rangeStart = s; body.rangeEnd = e; }
      var res = await fetch('/api/discovery/announce', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body)
      });
      var data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Falha ao procurar agentes');
      if (current) { current.lastAnnounce = data; renderInfo(); }
      showToast('📡 Aviso enviado para ' + data.targets + ' endereço(s). Os agentes devem aparecer em até 15 segundos.', 'success');
    } catch (err) {
      showToast(err.message, 'error');
    } finally {
      btn.disabled = false;
    }
  }

  async function startMigration(force) {
    var input = el('net-migrate-url');
    var targetUrl = (input ? input.value : '').trim();
    if (!targetUrl) {
      showToast('Informe o endereço do novo servidor (ex.: http://192.168.1.20:5000)', 'error');
      return;
    }
    var btn = el('btn-net-migrate');
    btn.disabled = true;
    try {
      var res = await fetch('/api/settings/migrate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ targetUrl: targetUrl, force: !!force })
      });
      var data = await res.json();
      if (!res.ok) {
        if (data.unreachable && !force) {
          if (confirm(data.error + '\n\nDeseja ativar a migração mesmo assim?')) {
            btn.disabled = false;
            return startMigration(true);
          }
          return;
        }
        throw new Error(data.error || 'Falha ao ativar migração');
      }
      fillForm(data.settings);
      showToast('🚚 Migração ativada! Os agentes conectados estão sendo redirecionados para ' + data.settings.migrateTo, 'success');
    } catch (err) {
      showToast(err.message, 'error');
    } finally {
      btn.disabled = false;
    }
  }

  async function stopMigration() {
    var btn = el('btn-net-migrate-stop');
    btn.disabled = true;
    try {
      var res = await fetch('/api/settings/migrate', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ targetUrl: '' })
      });
      var data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Falha ao cancelar migração');
      fillForm(data.settings);
      showToast('Migração automática desativada.', 'success');
    } catch (err) {
      showToast(err.message, 'error');
    } finally {
      btn.disabled = false;
    }
  }

  document.addEventListener('DOMContentLoaded', function () {
    var form = el('form-network');
    if (!form) return;
    form.addEventListener('submit', save);
    el('btn-net-suggest').addEventListener('click', suggest);
    el('btn-net-announce').addEventListener('click', announceNow);
    if (el('btn-net-migrate')) el('btn-net-migrate').addEventListener('click', function () { startMigration(false); });
    if (el('btn-net-migrate-stop')) el('btn-net-migrate-stop').addEventListener('click', stopMigration);

    // Faixa padrão da varredura vem da configuração
    load().catch(function () {});

    // Outro painel trocou a porta ou migração em progresso
    (function bind() {
      if (typeof state === 'undefined' || !state.socket) return setTimeout(bind, 300);
      state.socket.on('server_restarting', function (info) {
        showToast('Servidor mudando para a porta ' + info.port + '...', 'success');
        waitAndRedirect(window.location.protocol + '//' + window.location.hostname + ':' + info.port + '/', 0);
      });
      state.socket.on('migration_progress', function (info) {
        if (current) {
          current.migrateTo = info.migrateTo;
          current.migratedCount = info.count;
        }
        renderMigration(info);
      });
    })();
  });
})();
