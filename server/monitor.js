const db = require('./database');

const HEARTBEAT_TIMEOUT_MS = 45 * 1000; // 45 seconds without heartbeat -> offline
const CHECK_INTERVAL_MS = 10 * 1000;    // Check every 10 seconds

class ComputerMonitor {
  constructor(io) {
    this.io = io;
    this.timer = null;
    this.isRunning = false;
  }

  start() {
    if (this.isRunning) return;
    this.isRunning = true;
    console.log(`[Monitor] Serviço de monitoramento de computadores ativo (Timeout: ${HEARTBEAT_TIMEOUT_MS / 1000}s)`);

    this.timer = setInterval(() => this.checkComputers(), CHECK_INTERVAL_MS);
  }

  stop() {
    if (this.timer) {
      clearInterval(this.timer);
      this.timer = null;
    }
    this.isRunning = false;
  }

  checkComputers() {
    try {
      const computers = db.getAllComputers();
      const now = Date.now();
      let stateChanged = false;

      for (const comp of computers) {
        if (comp.status === 'online') {
          const elapsed = now - (comp.last_seen || 0);
          if (elapsed > HEARTBEAT_TIMEOUT_MS) {
            console.log(`[Monitor] Computador '${comp.name || comp.hostname}' (${comp.ip}) sem sinal ha ${Math.round(elapsed / 1000)}s -> Marcado OFFLINE.`);
            db.markComputerOffline(comp.id);
            stateChanged = true;

            if (this.io) {
              this.io.emit('computer_updated', db.getComputerById(comp.id));
            }
          }
        }
      }

      if (stateChanged && this.io) {
        this.io.emit('stats_updated', db.getStats());
        this.io.emit('logs_updated', db.getRecentLogs(10));
      }
    } catch (err) {
      console.error('[Monitor] Erro no ciclo de checagem:', err.message);
    }
  }
}

module.exports = ComputerMonitor;
