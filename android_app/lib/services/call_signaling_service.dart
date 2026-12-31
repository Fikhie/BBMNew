import 'dart:async';
import 'package:firebase_database/firebase_database.dart';

class CallSignalingService {
  CallSignalingService._();
  static final CallSignalingService instance = CallSignalingService._();

  final DatabaseReference _db = FirebaseDatabase.instance.ref();

  String callRoomId(String uidA, String uidB) {
    final pair = [uidA.trim(), uidB.trim()]..sort();
    return '${pair[0]}__${pair[1]}';
  }

  DatabaseReference directCallRef(String uidA, String uidB) {
    return _db.child('tau_calls').child('direct').child(callRoomId(uidA, uidB));
  }

  DatabaseReference groupCallRef(String groupId) {
    return _db.child('tau_calls').child('group').child(groupId.trim());
  }

  Future<void> startDirectCall({
    required String callerUid,
    required String callerName,
    required String calleeUid,
    required String calleeName,
    required bool isVideo,
  }) async {
    final ref = directCallRef(callerUid, calleeUid);
    await ref.remove();
    await ref.set({
      'callerUid': callerUid,
      'callerName': callerName,
      'calleeUid': calleeUid,
      'calleeName': calleeName,
      'type': isVideo ? 'video' : 'audio',
      'status': 'ringing',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> acceptDirectCall(String uidA, String uidB) async {
    await directCallRef(uidA, uidB).update({
      'status': 'connected',
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> endDirectCall(String uidA, String uidB, {String status = 'ended'}) async {
    await directCallRef(uidA, uidB).update({
      'status': status,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Stream<Map<String, dynamic>?> watchDirectCall(String uidA, String uidB) {
    return directCallRef(uidA, uidB).onValue.map((event) {
      final val = event.snapshot.value;
      if (val is Map) {
        return Map<String, dynamic>.from(val);
      }
      return null;
    });
  }

  Future<void> setDirectDescription(
    String uidA,
    String uidB, {
    required String role, // 'offer' or 'answer'
    required String sdp,
    required String type,
  }) async {
    await directCallRef(uidA, uidB).child(role).set({
      'sdp': sdp,
      'type': type,
      'updatedAt': ServerValue.timestamp,
    });
  }

  Future<void> addDirectIceCandidate(
    String uidA,
    String uidB, {
    required String senderUid,
    required Map<String, dynamic> candidate,
  }) async {
    await directCallRef(uidA, uidB)
        .child('candidates')
        .child(senderUid)
        .push()
        .set(candidate);
  }

  Stream<Map<String, dynamic>> watchDirectIceCandidates(
    String uidA,
    String uidB, {
    required String remoteUid,
  }) {
    return directCallRef(uidA, uidB)
        .child('candidates')
        .child(remoteUid)
        .onChildAdded
        .map((event) {
      final val = event.snapshot.value;
      if (val is Map) {
        return {
          'id': event.snapshot.key ?? '',
          ...Map<String, dynamic>.from(val),
        };
      }
      return <String, dynamic>{};
    });
  }

  Future<void> joinGroupCall({
    required String groupId,
    required String uid,
    required String name,
    required bool isVideo,
  }) async {
    final ref = groupCallRef(groupId);
    await ref.child('meta').update({
      'type': isVideo ? 'video' : 'audio',
      'active': true,
      'updatedAt': ServerValue.timestamp,
    });
    await ref.child('participants').child(uid).set({
      'uid': uid,
      'name': name,
      'isVideo': isVideo,
      'muted': false,
      'joinedAt': ServerValue.timestamp,
    });
  }

  Future<void> setGroupParticipantState({
    required String groupId,
    required String uid,
    bool? muted,
    bool? isVideo,
  }) async {
    final updates = <String, dynamic>{'updatedAt': ServerValue.timestamp};
    if (muted != null) updates['muted'] = muted;
    if (isVideo != null) updates['isVideo'] = isVideo;
    await groupCallRef(groupId).child('participants').child(uid).update(updates);
  }

  Future<void> leaveGroupCall({
    required String groupId,
    required String uid,
  }) async {
    await groupCallRef(groupId).child('participants').child(uid).remove();
  }

  Stream<Map<String, dynamic>> watchGroupParticipants(String groupId) {
    return groupCallRef(groupId).child('participants').onValue.map((event) {
      final val = event.snapshot.value;
      if (val is Map) {
        return val.map(
          (k, v) => MapEntry(
            k.toString(),
            v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{},
          ),
        );
      }
      return <String, dynamic>{};
    });
  }
}
