/**
 * Varredura por faixa de IP e instalação remota do agente.
 * A senha é lida do campo, enviada uma única vez e limpa em seguida.
 */
(function () {
  function bindSocket() {
    if (typeof state === 'undefined' || !state.socket) {
      setTimeout(bindSocket, 300);
      return;
    }

    state.socket.on('scan_progress', function (p) {
      var bar = document.getElementById('scan-bar');
      if (bar) bar.style.width = Math.round((p.done / p.total) * 100) + '%';
      setElementText('scan-status', 'Varrendo... ' + p.done + ' de ' + p.total + ' IPs');
    });

    state.socket.on('deploy_progress', function (r) {
      var row = document.querySelector('[data-scan-ip="' + r.ip + '"] .scan-result');
      if (row) {
        row.textContent = r.ok ? '✅ Instalado' : '❌ ' + (r.error || 'Falha');
        row.style.color = r.ok ? '#10b981' : '#ef4444';
      }
      setElementText('deploy-status', 'Instalando... ' + r.done + ' de ' + r.total);
    });
  }

  function renderHosts(hosts) {
    var box = document.getElementById('scan-results');
    var deployForm = document.getElementById('form-deploy');

    if (!hosts.length) {
      box.innerHTML = '<div style="text-align:center;padding:1.5rem;color:var(--text-dim);">Nenhum micro Windows encontrado nesta faixa.</div>';
      deployForm.style.display = 'none';
      return;
    }

    var header = '<div style="display:flex;justify-content:space-between;align-items:center;padding:0.4rem 0.2rem;">' +
      '<span style="font-size:0.82rem;font-weight:600;color:var(--text-main);">' + hosts.length + ' micro(s) encontrado(s)</span>' +
      '<button type="button" class="btn btn-secondary" id="btn-toggle-all-checks" style="font-size:0.75rem;padding:0.25rem 0.6rem;">Marcar / Desmarcar Todos</button>' +
      '</div>';

    box.innerHTML = header + hosts.map(function (h) {
      var label = h.hostname ? escapeHtml(h.hostname) : 'Sem nome';
      var badge = h.registered
        ? '<span class="dept-tag">Agente ativo: ' + escapeHtml(h.registeredName) + '</span>'
        : '<span class="scan-result" style="font-size:0.78rem;color:var(--text-dim);">Sem agente</span>';
      var checked = h.registered ? '' : ' checked';
      return '<label data-scan-ip="' + h.ip + '" style="display:flex;align-items:center;gap:0.75rem;padding:0.6rem 0.9rem;background:var(--bg-primary);border:1px solid var(--border-color);border-radius:var(--radius-sm);cursor:pointer;">' +
        '<input type="checkbox" class="scan-check" value="' + h.ip + '"' + checked + '>' +
        '<span style="font-family:monospace;font-weight:700;min-width:120px;">' + h.ip + '</span>' +
        '<span style="flex:1;">' + label + '<div style="font-size:0.7rem;color:var(--text-dim);font-family:monospace;">' +
        (h.mac ? h.mac + ' · ' : '') + 'detectado por: ' + (h.methods || []).join(', ') + '</div></span>' + badge + '</label>';
    }).join('');

    var toggleBtn = document.getElementById('btn-toggle-all-checks');
    if (toggleBtn) {
      toggleBtn.addEventListener('click', function () {
        var checks = document.querySelectorAll('.scan-check');
        var anyUnchecked = Array.prototype.some.call(checks, function (c) { return !c.checked; });
        checks.forEach(function (c) { c.checked = anyUnchecked; });
      });
    }

    deployForm.style.display = 'block';
  }

  function setupScan() {
    var form = document.getElementById('form-scan');
    if (!form) return;

    form.addEventListener('submit', async function (e) {
      e.preventDefault();
      var btn = document.getElementById('btn-run-scan');
      btn.disabled = true;
      btn.textContent = 'Varrendo...';
      document.getElementById('scan-bar').style.width = '0%';
      document.getElementById('scan-results').innerHTML = '';
      setElementText('scan-status', 'Iniciando varredura...');

      try {
        var res = await fetch('/api/scan', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            startIp: document.getElementById('scan-start').value.trim(),
            endIp: document.getElementById('scan-end').value.trim()
          })
        });
        var data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Falha na varredura');

        document.getElementById('scan-bar').style.width = '100%';
        setElementText('scan-status', data.hosts.length + ' micro(s) encontrado(s) em ' + data.total + ' IPs.');
        renderHosts(data.hosts);
      } catch (err) {
        setElementText('scan-status', 'Erro: ' + err.message);
        showToast(err.message, 'error');
      } finally {
        btn.disabled = false;
        btn.textContent = 'Varrer';
      }
    });
  }

  function setupDeploy() {
    var form = document.getElementById('form-deploy');
    if (!form) return;

    form.addEventListener('submit', async function (e) {
      e.preventDefault();
      var ips = Array.prototype.map.call(document.querySelectorAll('.scan-check:checked'), function (c) { return c.value; });
      if (!ips.length) {
        showToast('Selecione ao menos um micro', 'error');
        return;
      }

      var passField = document.getElementById('deploy-pass');
      var btn = document.getElementById('btn-run-deploy');
      btn.disabled = true;
      setElementText('deploy-status', 'Instalando... 0 de ' + ips.length);

      try {
        var res = await fetch('/api/deploy', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            ips: ips,
            username: document.getElementById('deploy-user').value.trim(),
            password: passField.value
          })
        });
        var data = await res.json();
        if (!res.ok) throw new Error(data.error || 'Falha na instalação');

        var okCount = data.results.filter(function (r) { return r.ok; }).length;
        setElementText('deploy-status', 'Concluído: ' + okCount + ' de ' + data.results.length + ' instalados com sucesso.');
        showToast(okCount + ' agente(s) instalado(s)', okCount ? 'success' : 'error');
        setTimeout(loadComputers, 5000);
      } catch (err) {
        setElementText('deploy-status', 'Erro: ' + err.message);
        showToast(err.message, 'error');
      } finally {
        passField.value = '';
        btn.disabled = false;
      }
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    bindSocket();
    setupScan();
    setupDeploy();
  });
})();
