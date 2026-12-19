/// 「我要真实的」护栏：release 包必须是真实签名，私钥绝不随源码包分发。
///
/// 旧版 `build.gradle.kts` 的 release 用 `signingConfigs.getByName("debug")`
/// —— 打着「已签名」的旗号实际是 Android debug key，任何人都能伪造同名包
/// 覆盖安装。这是「不真实」里最危险的一处：它直接关系到钱包能不能被仿冒。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();
  final releaseScript = File('tool/release.sh').readAsStringSync();
  final gitignore = File('.gitignore').readAsStringSync();

  group('真实 release 签名', () {
    test('release 不再引用 debug 签名', () {
      expect(gradle.contains('signingConfigs.getByName("debug")'), isFalse,
          reason: 'release 用 debug key = 可被任意第三方仿冒，不是真实签名');
      expect(gradle.contains('create("release")'), isTrue,
          reason: '必须有独立的 release signingConfig');
    });

    test('签名配置从 key.properties 读取，且 keystore 缺失时 fail-closed', () {
      expect(gradle.contains('rootProject.file("key.properties")'), isTrue);
      expect(gradle.contains('hasReleaseKeystore'), isTrue);
      // 缺密钥时 signingConfig 保持 null → 产出未签名包由脚本报错，
      // 绝不悄悄退回 debug key。
      expect(gradle.contains('if (hasReleaseKeystore)'), isTrue);
    });

    test('私钥不进源码包、不进版本库', () {
      expect(releaseScript.contains('*.jks'), isTrue,
          reason: '源码包必须排除 *.jks');
      expect(releaseScript.contains('key.properties'), isTrue,
          reason: '源码包必须排除 key.properties（含明文密码）');
      expect(gitignore.contains('android/key.properties'), isTrue);
      expect(gitignore.contains('android/app/*.jks'), isTrue);
    });

    test('源码包纳入 gradle 配置（配置可交付，私钥不可）', () {
      expect(releaseScript.contains('android/app/build.gradle.kts'), isTrue);
    });
  });
}
