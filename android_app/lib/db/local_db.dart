import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class LocalDb {
  LocalDb._();
  static final LocalDb instance = LocalDb._();
  static Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'bbm_clone.db');

    return openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE contacts (
            pin TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            status_msg TEXT DEFAULT '',
            last_seen INTEGER DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            peer_pin TEXT NOT NULL,
            is_me INTEGER NOT NULL,
            msg_type TEXT NOT NULL,
            content TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');

        await db.execute(
          'CREATE INDEX idx_messages_peer ON messages (peer_pin, created_at)',
        );
      },
    );
  }

  Future<void> upsertContact({
    required String pin,
    required String name,
    String statusMsg = '',
  }) async {
    final db = await database;
    await db.insert(
      'contacts',
      {
        'pin': pin.trim().toUpperCase(),
        'name': name.trim(),
        'status_msg': statusMsg,
        'last_seen': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List>> getContacts() async {
    final db = await database;
    return db.query('contacts', orderBy: 'name ASC');
  }

  Future<void> insertMessage({
    required String id,
    required String peerPin,
    required bool isMe,
    required String msgType, // 'text' atau 'ping'
    required String content,
    required String status, // 'pending', 'sent', 'delivered', 'read'
    int? createdAt,
  }) async {
    final db = await database;
    await db.insert(
      'messages',
      {
        'id': id,
        'peer_pin': peerPin.trim().toUpperCase(),
        'is_me': isMe ? 1 : 0,
        'msg_type': msgType,
        'content': content,
        'status': status,
        'created_at': createdAt ?? DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> updateMessageStatus(String id, String newStatus) async {
    final db = await database;
    await db.update(
      'messages',
      {'status': newStatus},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List>> getMessagesByPeer(String peerPin) async {
    final db = await database;
    return db.query(
      'messages',
      where: 'peer_pin = ?',
      whereArgs: [peerPin.trim().toUpperCase()],
      orderBy: 'created_at ASC',
    );
  }
}
