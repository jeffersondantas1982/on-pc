const Database = require('better-sqlite3');
const path = require('path');
const fs = require('fs');

const dbPath = path.join(__dirname, '..', 'data', 'monitor.db');
const dataDir = path.dirname(dbPath);

if (!fs.existsSync(dataDir)) {
  fs.mkdirSync(dataDir, { recursive: true });
}

const db = new Database(dbPath);

// Enable WAL mode for performance
db.pragma('journal_mode = WAL');

// Drop any old devices table if it exists to clean up all printer data
db.exec(`
  DROP TABLE IF EXISTS devices;
  DROP TABLE IF EXISTS event_logs;

  CREATE TABLE IF NOT EXISTS computers (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    hostname TEXT NOT NULL UNIQUE,
    name TEXT,
    ip TEXT NOT NULL,
    mac TEXT,
    os TEXT,
    user TEXT,
    department TEXT DEFAULT 'Geral',
    status TEXT NOT NULL DEFAULT 'offline', -- 'online' or 'offline'
    cpu_usage REAL DEFAULT 0,
    memory_usage REAL DEFAULT 0,
    disk_usage REAL DEFAULT 0,
    disk_free TEXT,
    temperature REAL DEFAULT NULL,
    uptime INTEGER DEFAULT 0,
    last_seen INTEGER, -- unix timestamp in ms
    notes TEXT,
    created_at INTEGER DEFAULT (strftime('%s', 'now') * 1000)
  );

  CREATE INDEX IF NOT EXISTS idx_comp_status ON computers (status);
  CREATE INDEX IF NOT EXISTS idx_comp_ip ON computers (ip);
  CREATE INDEX IF NOT EXISTS idx_comp_dept ON computers (department);

  CREATE TABLE IF NOT EXISTS event_logs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    computer_id INTEGER,
    computer_name TEXT,
    event TEXT NOT NULL, -- 'online', 'offline'
    details TEXT,
    created_at INTEGER DEFAULT (strftime('%s', 'now') * 1000)
  );

  CREATE TABLE IF NOT EXISTS settings (
    key TEXT PRIMARY KEY,
    value TEXT
  );

  CREATE INDEX IF NOT EXISTS idx_logs_created ON event_logs (created_at DESC);
`);

// Migrações seguras de colunas caso o banco já exista
try { db.exec(`ALTER TABLE computers ADD COLUMN disk_usage REAL DEFAULT 0;`); } catch(e){}
try { db.exec(`ALTER TABLE computers ADD COLUMN disk_free TEXT DEFAULT '';`); } catch(e){}
try { db.exec(`ALTER TABLE computers ADD COLUMN temperature REAL DEFAULT NULL;`); } catch(e){}
try { db.exec(`ALTER TABLE computers ADD COLUMN wallpaper_synced_ver INTEGER DEFAULT 0;`); } catch(e){}

// Prepared statements
const stmts = {
  getSetting: db.prepare(`SELECT value FROM settings WHERE key = ?`),
  setSetting: db.prepare(`INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value`),
  updateWallpaperSync: db.prepare(`UPDATE computers SET wallpaper_synced_ver = ? WHERE LOWER(hostname) = LOWER(?)`),
  getAllComputers: db.prepare(`SELECT * FROM computers ORDER BY status ASC, name ASC, hostname ASC`),
  getComputerById: db.prepare(`SELECT * FROM computers WHERE id = ?`),
  getComputerByHostname: db.prepare(`SELECT * FROM computers WHERE LOWER(hostname) = LOWER(?)`),
  
  upsertHeartbeat: db.prepare(`
    INSERT INTO computers (hostname, name, ip, mac, os, user, status, cpu_usage, memory_usage, disk_usage, disk_free, temperature, uptime, last_seen)
    VALUES (@hostname, COALESCE(@name, @hostname), @ip, @mac, @os, @user, 'online', @cpu_usage, @memory_usage, @disk_usage, @disk_free, @temperature, @uptime, @last_seen)
    ON CONFLICT(hostname) DO UPDATE SET
      ip = excluded.ip,
      mac = COALESCE(excluded.mac, computers.mac),
      os = COALESCE(excluded.os, computers.os),
      user = COALESCE(excluded.user, computers.user),
      status = 'online',
      cpu_usage = excluded.cpu_usage,
      memory_usage = excluded.memory_usage,
      disk_usage = COALESCE(excluded.disk_usage, computers.disk_usage),
      disk_free = COALESCE(excluded.disk_free, computers.disk_free),
      temperature = COALESCE(excluded.temperature, computers.temperature),
      uptime = excluded.uptime,
      last_seen = excluded.last_seen
  `),

  updateStatus: db.prepare(`UPDATE computers SET status = ? WHERE id = ?`),
  
  updateMetadata: db.prepare(`
    UPDATE computers SET
      name = @name,
      department = @department,
      notes = @notes
    WHERE id = @id
  `),

  deleteComputer: db.prepare(`DELETE FROM computers WHERE id = ?`),

  insertLog: db.prepare(`
    INSERT INTO event_logs (computer_id, computer_name, event, details, created_at)
    VALUES (?, ?, ?, ?, ?)
  `),

  getRecentLogs: db.prepare(`SELECT * FROM event_logs ORDER BY created_at DESC LIMIT 50`),
  
  getStats: db.prepare(`
    SELECT 
      COUNT(*) AS total,
      SUM(CASE WHEN status = 'online' THEN 1 ELSE 0 END) AS online,
      SUM(CASE WHEN status = 'offline' THEN 1 ELSE 0 END) AS offline
    FROM computers
  `)
};

module.exports = {
  db,
  
  getAllComputers() {
    return stmts.getAllComputers.all();
  },

  getComputerById(id) {
    return stmts.getComputerById.get(id);
  },

  getStats() {
    const s = stmts.getStats.get();
    return {
      total: s.total || 0,
      online: s.online || 0,
      offline: s.offline || 0
    };
  },

  recordHeartbeat(data) {
    const now = Date.now();
    const existing = stmts.getComputerByHostname.get(data.hostname);
    const wasOffline = existing ? existing.status === 'offline' : true;

    let finalMac = data.mac || null;
    if (finalMac && /^02-00-4C|^00-00-00/i.test(finalMac)) {
      finalMac = existing?.mac || null;
    } else if (!finalMac && existing?.mac) {
      finalMac = existing.mac;
    }

    stmts.upsertHeartbeat.run({
      hostname: data.hostname,
      name: existing?.name || data.hostname,
      ip: data.ip,
      mac: finalMac,
      os: data.os || 'Windows',
      user: data.user || 'N/A',
      cpu_usage: Number(data.cpu_usage || 0),
      memory_usage: Number(data.memory_usage || 0),
      disk_usage: Number(data.disk_usage || 0),
      disk_free: data.disk_free ? String(data.disk_free) : '',
      temperature: data.temperature !== undefined && data.temperature !== null && !isNaN(Number(data.temperature)) ? Number(data.temperature) : null,
      uptime: Number(data.uptime || 0),
      last_seen: now
    });

    const updated = stmts.getComputerByHostname.get(data.hostname);

    if (wasOffline && updated) {
      stmts.insertLog.run(
        updated.id,
        updated.name || updated.hostname,
        'online',
        `Computador ligou / conectou (IP: ${data.ip}, Usuário: ${data.user || 'N/A'})`,
        now
      );
    }

    return { computer: updated, statusChanged: wasOffline };
  },

  markComputerOffline(id) {
    const comp = stmts.getComputerById.get(id);
    if (!comp || comp.status === 'offline') return false;

    stmts.updateStatus.run('offline', id);
    stmts.insertLog.run(
      id,
      comp.name || comp.hostname,
      'offline',
      `Computador parou de responder ou foi desligado`,
      Date.now()
    );
    return true;
  },

  updateComputerMetadata(id, data) {
    stmts.updateMetadata.run({
      id,
      name: data.name,
      department: data.department || 'Geral',
      notes: data.notes || ''
    });
    return stmts.getComputerById.get(id);
  },

  deleteComputer(id) {
    const comp = stmts.getComputerById.get(id);
    if (!comp) return false;
    stmts.deleteComputer.run(id);
    return true;
  },

  addLog(computerId, computerName, event, details) {
    stmts.insertLog.run(computerId || null, computerName || 'Geral', event, details || '', Date.now());
  },

  getRecentLogs(limit = 50) {
    return stmts.getRecentLogs.all();
  },

  getSetting(key, defaultValue = null) {
    const row = stmts.getSetting.get(key);
    return row ? row.value : defaultValue;
  },

  setSetting(key, value) {
    stmts.setSetting.run(key, typeof value === 'object' ? JSON.stringify(value) : String(value));
  },

  getWallpaperSettings() {
    const raw = this.getSetting('wallpaper_config');
    if (!raw) {
      return {
        enabled: false,
        version: 1,
        style: 'Fill', // 'Fill', 'Fit', 'Stretch', 'Center', 'Tile'
        updatedAt: null
      };
    }
    try {
      return JSON.parse(raw);
    } catch (e) {
      return { enabled: false, version: 1, style: 'Fill', updatedAt: null };
    }
  },

  setWallpaperSettings(settings) {
    const current = this.getWallpaperSettings();
    const updated = {
      ...current,
      ...settings,
      updatedAt: Date.now()
    };
    this.setSetting('wallpaper_config', updated);
    return updated;
  },

  updateWallpaperSync(hostname, version) {
    if (!hostname) return;
    stmts.updateWallpaperSync.run(Number(version) || 0, hostname);
  }
};

