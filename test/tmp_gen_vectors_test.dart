import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sui_dart/cryptography/ed25519_keypair.dart';

void main() {
  test('gen vectors', () {
    const mnemonic = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    final kp = Ed25519Keypair.fromMnemonics(mnemonic);
    final pub = kp.publicKeyBytes();
    final addr = kp.getPublicKey().toSuiAddress();
    // 交易字节：用一段固定内容，模拟 BCS 序列化后的 PTB
    final tx = Uint8List.fromList(List.generate(64, (i) => (i * 7 + 3) & 0xff));
    final signed = kp.signTransactionBlock(tx);
    final msg = utf8.encode('Mizu native signer vector');
    final personal = kp.signPersonalMessage(Uint8List.fromList(msg));
    // ignore: avoid_print
    print('VEC secret=${_hex(kp.getSecretKey())}');
    // ignore: avoid_print
    print('VEC pub=${_hex(pub)}');
    // ignore: avoid_print
    print('VEC address=$addr');
    // ignore: avoid_print
    print('VEC txHex=${_hex(tx)}');
    // ignore: avoid_print
    print('VEC txSig=${signed.signature}');
    // ignore: avoid_print
    print('VEC msgHex=${_hex(Uint8List.fromList(msg))}');
    // ignore: avoid_print
    print('VEC msgSig=${personal.signature}');
  });
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
