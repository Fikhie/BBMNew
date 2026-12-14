const express = require('express');
const http = require('http');
const { Server } = require('socket.io');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const app = express();
const server = http.createServer(app);
const io = new Server(server, {
  cors: { origin: '*' },
  pingInterval: 25000,
  pingTimeout: 60000,
});

// Karakter PIN 9 digit tanpa 0, O, 1, I agar mudah dibaca
const PIN_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const USERS_FILE = path.join(__dirname, 'users.json');

// Penyimpanan akun permanen di server: { [pin]: { pin, name, pm, createdAt } }
let usersByPin = {};
if (fs.existsSync(USERS_FILE)) {
  try {
    usersByPin = JSON.parse(fs.readFileSync(USERS_FILE, 'utf8'));
  } catch (err) {
    console.error('Gagal membaca users.json, membuat baru:', err.message);
    usersByPin = {};
  }
}

function saveUsersToDisk() {
  const tempFile = `${USERS_FILE}.tmp`;
  fs.writeFileSync(tempFile, JSON.stringify(usersByPin, null, 2), 'utf8');
  fs.renameSync(tempFile, USERS_FILE);
}

const pendingPins = new Set();       // Mencegah bentrok saat 2 pendaftaran diproses bersamaan
const onlinePinToSocket = new Map(); // pin -> socket.id yang sedang aktif
const socketToPin = new Map();       // socket.id -> pin
const offlineQueue = new Map();      // pin -> array pesan yang tertunda saat offline

function generatePin9() {
  let pin = '';
  for (let i = 0; i < 9; i++) {
    const idx = crypto.randomInt(0, PIN_CHARS.length);
    pin += PIN_CHARS[idx];
  }
  return pin;
}

function reserveUniquePin() {
  let pin = generatePin9();
  while (usersByPin[pin] || pendingPins.has(pin)) {
    pin = generatePin9();
  }
  pendingPins.add(pin);
  return pin;
}

function releaseReservedPin(pin) {
  pendingPins.delete(pin);
}

function enqueueOfflineMessage(targetPin, payload) {
  if (!offlineQueue.has(targetPin)) {
    offlineQueue.set(targetPin, []);
  }
  offlineQueue.get(targetPin).push(payload);
}

function flushOfflineMessages(pin, socket) {
  const queue = offlineQueue.get(pin);
  if (!queue || queue.length === 0) return;

  while (queue.length > 0) {
    const msg = queue.shift();
    socket.emit('message:incoming', msg);
  }
}

app.get('/', (req, res) => {
  res.json({
    status: 'ok',
    service: 'BBM-style Socket.IO Server',
    registeredUsersCount: Object.keys(usersByPin).length,
    onlineUsersCount: onlinePinToSocket.size,
  });
});

io.on('connection', (socket) => {
  console.log('Socket masuk:', socket.id, 'pin:', registeredPin);

  // 1A. Daftar akun baru -> Server terbitkan PIN 9 karakter unik & simpan permanen
  socket.on('auth:register', (data = {}, ack) => {
    const name = String(data.name || '').trim();
    const pm = String(data.pm || 'Available - BBM').trim();

    if (!name) {
      if (typeof ack === 'function') {
        ack({ ok: false, error: 'Nama tampilan wajib diisi' });
      }
      return;
    }

    const pin = reserveUniquePin();
    try {
      const userRecord = {
        pin,
        name,
        pm,
        createdAt: Date.now(),
      };

      usersByPin[pin] = userRecord;
      saveUsersToDisk();

      if (!offlineQueue.has(pin)) {
        offlineQueue.set(pin, []);
      }

      onlinePinToSocket.set(pin, socket.id);
      socketToPin.set(socket.id, pin);

      console.log(`[REGISTER] name="${name}" pin=${pin} -> socket=${socket.id}`);

      if (typeof ack === 'function') {
        ack({ ok: true, user: userRecord });
      } else {
        socket.emit('auth:registered', { ok: true, user: userRecord });
      }
    } catch (err) {
      console.error('[REGISTER ERROR]', err);
      if (typeof ack === 'function') {
        ack({ ok: false, error: 'Gagal menyimpan akun di server' });
      }
    } finally {
      releaseReservedPin(pin);
    }
  });

  // 1B. Login memakai PIN 9 karakter yang sudah terdaftar di server
  socket.on('auth:login', (data = {}, ack) => {
    const pin = String(data.pin || '').trim().toUpperCase();
    const userRecord = usersByPin[pin];

    if (!pin || !userRecord) {
      if (typeof ack === 'function') {
        ack({ ok: false, error: 'PIN tidak ditemukan di server. Periksa kembali atau daftar baru.' });
      } else {
        socket.emit('auth:login_result', {
          ok: false,
          error: 'PIN tidak ditemukan di server. Periksa kembali atau daftar baru.',
        });
      }
      return;
    }

    if (!offlineQueue.has(pin)) {
      offlineQueue.set(pin, []);
    }

    onlinePinToSocket.set(pin, socket.id);
    socketToPin.set(socket.id, pin);

    console.log(`[LOGIN] name="${userRecord.name}" pin=${pin} -> socket=${socket.id}`);

    if (typeof ack === 'function') {
      ack({ ok: true, user: userRecord });
    } else {
      socket.emit('auth:login_result', { ok: true, user: userRecord });
    }

    flushOfflineMessages(pin, socket);
  });

  // 2. Kirim pesan teks atau PING!!!
  socket.on('message:send', (payload = {}, ack) => {
    const fromPin = socketToPin.get(socket.id);
    const toPin = String(payload.toPin || '').trim().toUpperCase();
    const msgId = payload.id || `msg_${Date.now()}_${crypto.randomBytes(3).toString('hex')}`;
    const msgType = payload.type === 'ping' ? 'ping' : 'text';
    const content = msgType === 'ping' ? 'PING!!!' : String(payload.content || '');
    const createdAt = payload.createdAt || Date.now();

    console.log(`[MSG] from=${fromPin || '-'} to=${toPin} type=${msgType} id=${msgId}`);

    if (!fromPin || !usersByPin[toPin]) {
      if (typeof ack === 'function') {
        ack({ ok: false, error: 'PIN pengirim belum login atau PIN tujuan tidak terdaftar' });
      }
      return;
    }

    const packet = {
      id: msgId,
      fromPin,
      fromName: usersByPin[fromPin]?.name || fromPin,
      toPin,
      type: msgType,
      content,
      createdAt,
    };

    if (typeof ack === 'function') {
      ack({ ok: true, id: msgId, status: 'sent' });
    }
    socket.emit('message:status', {
      id: msgId,
      toPin,
      status: 'sent',
      at: Date.now(),
    });

    const targetSocketId = onlinePinToSocket.get(toPin);
    if (targetSocketId && io.sockets.sockets.get(targetSocketId)) {
      io.to(targetSocketId).emit('message:incoming', packet);
    } else {
      enqueueOfflineMessage(toPin, packet);
    }
  });

  // 3. Konfirmasi D (Delivered) dari HP penerima setelah pesan masuk & tersimpan di SQLite lokal
  socket.on('message:delivered', (data = {}) => {
    const receiverPin = socketToPin.get(socket.id);
    const senderPin = String(data.fromPin || '').trim().toUpperCase();
    const msgId = data.id;

    if (!receiverPin || !senderPin || !msgId) return;

    const senderSocketId = onlinePinToSocket.get(senderPin);
    if (senderSocketId) {
      io.to(senderSocketId).emit('message:status', {
        id: msgId,
        byPin: receiverPin,
        status: 'delivered',
        at: Date.now(),
      });
    }
  });

  // 4. Konfirmasi R (Read) dari HP penerima saat ruang chat dibuka & pesan terlihat
  socket.on('message:read', (data = {}) => {
    const readerPin = socketToPin.get(socket.id);
    const senderPin = String(data.fromPin || '').trim().toUpperCase();
    const ids = Array.isArray(data.ids) ? data.ids : data.id ? [data.id] : [];

    if (!readerPin || !senderPin || ids.length === 0) return;

    const senderSocketId = onlinePinToSocket.get(senderPin);
    if (senderSocketId) {
      for (const msgId of ids) {
        io.to(senderSocketId).emit('message:status', {
          id: msgId,
          byPin: readerPin,
          status: 'read',
          at: Date.now(),
        });
      }
    }
  });

  // 5. Cek apakah PIN tujuan terdaftar di server
  socket.on('contact:check_pin', (data = {}, ack) => {
    const targetPin = String(data.pin || '').trim().toUpperCase();
    const user = usersByPin[targetPin];
    const isOnline = onlinePinToSocket.has(targetPin);
    if (typeof ack === 'function') {
      ack({
        ok: true,
        pin: targetPin,
        exists: Boolean(user),
        name: user ? user.name : null,
        pm: user ? user.pm : null,
        online: isOnline,
      });
    }
  });

  socket.on('disconnect', () => {
    const pin = socketToPin.get(socket.id);
    if (pin) {
      if (onlinePinToSocket.get(pin) === socket.id) {
        onlinePinToSocket.delete(pin);
      }
      socketToPin.delete(socket.id);
    }
    console.log(`[DISCONNECT] socket=${socket.id} pin=${pin || '-'}`);
  });
});

const PORT = process.env.PORT || 3000;
server.listen(PORT, '0.0.0.0', () => {
  console.log(`Server berjalan di http://0.0.0.0:${PORT}`);
});
