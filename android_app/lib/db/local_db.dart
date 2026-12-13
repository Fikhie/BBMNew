import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class LocalDb {
  LocalDb._();
  static final LocalDb instance = LocalDb._();

  static Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDb();
    return _database!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'app_chat.db');

    return openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE contacts (
            pin TEXT PRIMARY KEY,
            name TEXT,
            status_msg TEXT,
            last_seen INTEGER
          )
        ''');

        await db.execute('''
          CREATE TABLE messages (
            id TEXT PRIMARY KEY,
            peer_pin TEXT,
            sender_pin TEXT,
            is_me INTEGER,
            msg_type TEXT,
            content TEXT,
            status TEXT,
            created_at INTEGER
          )
        ''');
      },
    );
  }

  Future<void> upsertContact({
    required String pin,
    required String name,
    String statusMsg = '',
    int? lastSeen,
  }) async {
    final db = await database;
    await db.insert(
      'contacts',
      {
        'pin': pin.trim().toUpperCase(),
        'name': name.trim(),
        'status_msg': statusMsg,
        'last_seen': lastSeen ?? DateTime.now().millisecondsSinceEpoch,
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
    required String senderPin,
    required bool isMe,
    required String msgType,
    required String content,
    required String status,
    int? createdAt,
  }) async {
    final db = await database;
    await db.insert(
      'messages',
      {
        'id': id,
        'peer_pin': peerPin.trim().toUpperCase(),
        'sender_pin': senderPin.trim().toUpperCase(),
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
