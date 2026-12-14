const express = require('express');
const http = require('http');
const { Server } = require('socket.io');

const app = express();
const server = http.createServer(app);
const io = new Server(server, {
  cors: {
    origin: '*',
  },
});

const PORT = process.env.PORT || 3000;

const pinToSocket = new Map();
const offlineQueue = new Map();

app.get('/', (req, res) => {
  res.json({
    status: 'ok',
    service: 'bbm-lokal-server',
    onlinePins: Array.from(pinToSocket.keys()),
  });
});

function enqueueOfflineMessage(toPin, payload) {
  const list = offlineQueue.get(toPin) || [];
  list.push(payload);
  offlineQueue.set(toPin, list);
}

function flushOfflineMessages(pin, targetSocket) {
  const pending = offlineQueue.get(pin);
  if (!pending || pending.length === 0) return;
  offlineQueue.delete(pin);

  for (const msg of pending) {
    targetSocket.emit('receive_message', msg);
  }
}

io.on('connection', (socket) => {
  const queryPin = (socket.handshake.query?.pin || '').toString().trim().toUpperCase();
  let registeredPin = queryPin || null;

  console.log('[SOCKET CONNECT]', {
    socketId: socket.id,
    queryPin: registeredPin || '(belum ada PIN)',
  });

  if (registeredPin) {
    pinToSocket.set(registeredPin, socket.id);
    flushOfflineMessages(registeredPin, socket);
  }

  socket.on('register_pin', (data = {}) => {
    const pin = (data.pin || '').toString().trim().toUpperCase();
    if (!pin) return;
    registeredPin = pin;
    pinToSocket.set(pin, socket.id);
    console.log('[PIN REGISTERED]', { pin, socketId: socket.id });
    flushOfflineMessages(pin, socket);
  });

  socket.on('send_message', (data = {}) => {
    const fromPin = (data.fromPin || registeredPin || '').toString().trim().toUpperCase();
    const toPin = (data.toPin || '').toString().trim().toUpperCase();
    if (!fromPin || !toPin) return;

    const payload = {
      id: (data.id || `${Date.now()}`).toString(),
      fromPin,
      toPin,
      msgType: (data.msgType || data.type || 'text').toString(),
      content: (data.content || '').toString(),
      createdAt: typeof data.createdAt === 'number' ? data.createdAt : Date.now(),
    };

    console.log('[SEND MESSAGE]', { id: payload.id, fromPin, toPin, type: payload.msgType });

    const targetSocketId = pinToSocket.get(toPin);
    if (targetSocketId) {
      io.to(targetSocketId).emit('receive_message', payload);
    } else {
      enqueueOfflineMessage(toPin, payload);
    }
  });

  socket.on('message_delivered', (data = {}) => {
    const messageId = (data.messageId || '').toString();
    const toPin = (data.toPin || '').toString().trim().toUpperCase();
    if (!messageId || !toPin) return;

    const senderSocketId = pinToSocket.get(toPin);
    if (senderSocketId) {
      io.to(senderSocketId).emit('message_status', {
        messageId,
        status: 'delivered',
      });
    }
  });

  socket.on('message_read', (data = {}) => {
    const toPin = (data.toPin || '').toString().trim().toUpperCase();
    const messageIds = Array.isArray(data.messageIds) ? data.messageIds : [];
    if (!toPin || messageIds.length === 0) return;

    const senderSocketId = pinToSocket.get(toPin);
    if (senderSocketId) {
      for (const msgId of messageIds) {
        io.to(senderSocketId).emit('message_status', {
          messageId: msgId.toString(),
          status: 'read',
        });
      }
    }
  });

  socket.on('disconnect', () => {
    console.log('[SOCKET DISCONNECT]', { socketId: socket.id, pin: registeredPin });
    if (registeredPin && pinToSocket.get(registeredPin) === socket.id) {
      pinToSocket.delete(registeredPin);
    }
  });
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`Server berjalan di http://0.0.0.0:${PORT}`);
});
