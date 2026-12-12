const express = require('express');
const http = require('http');
const { Server } = require('socket.io');
const crypto = require('crypto');

const app = express();
const server = http.createServer(app);
const io = new Server(server, {
  cors: { origin: '*' },
  pingInterval: 25000,
  pingTimeout: 60000,
});

// Karakter PIN 9 digit tanpa 0, O, 1, I agar mudah dibaca
const PIN_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

// Penyimpanan sementara di memori (untuk produksi, pindahkan ke SQLite/PostgreSQL/Redis)
const registeredPins = new Set();        // Daftar semua PIN 9 karakter yang valid
const onlinePinToSocket = new Map();     // pin -> socket.id yang sedang aktif
const socketToPin = new Map();           // socket.id -> pin
const offlineQueue = new Map();          // pin -> array pesan yang tertunda saat offline

function generatePin9() {
  let pin = '';
  for (let i = 0; i < 9; i++) {
    const idx = crypto.randomInt(0, PIN_CHARS.length);
    pin += PIN_CHARS[idx];
  }
  return pin;
}

function createUniquePin() {
  let pin = generatePin9();
  while (registeredPins.has(pin)) {
    pin = generatePin9();
  }
  registeredPins.add(pin);
  offlineQueue.set(pin, []);
  return pin;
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
    registeredPinsCount: registeredPins.size,
    onlineUsersCount: onlinePinToSocket.size,
  });
});

io.on('connection', (socket) => {
  console.log(`[CONNECT] socket=${socket.id}`);

  // 1. Registrasi PIN baru atau login memakai PIN 9 karakter yang sudah ada
  socket.on('auth:register_or_login', (data = {}, ack) => {
    let pin = (data.existingPin || '').trim().toUpperCase();

    if (pin && /^[A-Z0-9]{9}$/.test(pin)) {
      registeredPins.add(pin);
      if (!offlineQueue.has(pin)) offlineQueue.set(pin, []);
    } else {
      pin = createUniquePin();
    }

    onlinePinToSocket.set(pin, socket.id);
    socketToPin.set(socket.id, pin);

    console.log(`[AUTH] pin=${pin} -> socket=${socket.id}`);

    if (typeof ack === 'function') {
      ack({ ok: true, pin });
    } else {
      socket.emit('auth:registered', { pin });
    }

    flushOfflineMessages(pin, socket);
  });

  // 2. Kirim pesan teks atau PING!!!
  socket.on('message:send', (payload = {}, ack) => {
    const fromPin = socketToPin.get(socket.id);
    const toPin = (payload.toPin || '').trim().toUpperCase();
    const msgId = payload.id || `msg_${Date.now()}_${crypto.randomBytes(3).toString('hex')}`;
    const msgType = payload.type === 'ping' ? 'ping' : 'text';
    const content = msgType === 'ping' ? 'PING!!!' : String(payload.content || '');
    const createdAt = payload.createdAt || Date.now();

    if (!fromPin || !/^[A-Z0-9]{9}$/.test(toPin)) {
      if (typeof ack === 'function') {
        ack({ ok: false, error: 'PIN pengirim atau tujuan tidak valid' });
      }
      return;
    }

    const packet = {
      id: msgId,
      fromPin,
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
    const senderPin = (data.fromPin || '').trim().toUpperCase();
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
    const senderPin = (data.fromPin || '').trim().toUpperCase();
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

  // 5. Cek apakah PIN tujuan terdaftar
  socket.on('contact:check_pin', (data = {}, ack) => {
    const targetPin = (data.pin || '').trim().toUpperCase();
    const exists = registeredPins.has(targetPin);
    const isOnline = onlinePinToSocket.has(targetPin);
    if (typeof ack === 'function') {
      ack({ ok: true, pin: targetPin, exists, online: isOnline });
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
server.listen(PORT, () => {
  console.log(`Server berjalan di http://localhost:${PORT}`);
});
