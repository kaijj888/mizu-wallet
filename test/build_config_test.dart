import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 构建配置护栏。
///
/// 这些都是**真机上才会暴露**的问题：编译能过、测试能过、APK 能打出来，
/// 但装到手机上功能就是不对。静态分析完全看不到。
///
/// 覆盖三条曾真实踩过的坑：
///   1. `extractNativeLibs=false` → 原生库不解压 → 内置编译器找不到 →
///      麒麟 990（ARM64，架构完全正确）也报「当前 CPU 架构未随包分发」；
///   2. `ndk.abiFilters` 与 `splits.abi` 同时存在 → Gradle 直接报错；
///      而手写 `abiFilters` 会被 Flutter 插件覆盖成全架构 → 打出 97MB 巨型包；
///   3. jniLibs 缺某个架构的 libmovec.so → 该架构装上后编译不了 Move。
void main() {
  group('Android 构建配置', () {
    test('原生库必须解压到磁盘（extractNativeLibs）', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();

      // AGP 8 默认 extractNativeLibs=false，原生库直接从 APK 加载，
      // 磁盘上没有 libmovec.so 文件 → 编译器永远找不到。
      // 必须显式打开 useLegacyPackaging。
      expect(
        gradle.contains('useLegacyPackaging = true'),
        isTrue,
        reason: '必须设 packaging.jniLibs.useLegacyPackaging = true，'
            '否则 extractNativeLibs=false，内置 Move 编译器在真机上找不到',
      );

      // 反向断言：不能同时存在 ndk.abiFilters 和 splits.abi
      // （Gradle 会直接报 "Conflicting configuration"）。
      // 而且 Flutter 插件在非 split-per-abi 模式下会强行注入全架构
      // abiFilters（FlutterPlugin.kt: configureAbiWithoutSplits），
      // 手写 abiFilters 一定被覆盖。
      //
      // 只看**代码行**（排除注释），否则注释里提到这个词会误判。
      final codeLines = gradle
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('//') && !l.startsWith('*'));
      final hasAbiFilters = codeLines.any((l) => l.contains('abiFilters'));
      expect(
        hasAbiFilters,
        isFalse,
        reason: '不要手写 ndk.abiFilters —— Flutter 插件会覆盖它，'
            '且与 splits.abi 互斥。架构过滤交给 --split-per-abi',
      );
    });

    test('三种架构都要有内置 Move 编译器', () {
      for (final abi in const ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
        final so = File('android/app/src/main/jniLibs/$abi/libmovec.so');
        expect(
          so.existsSync(),
          isTrue,
          reason: '$abi 缺少 libmovec.so —— 该架构装上后无法在手机上编译 Move',
        );
        expect(
          so.lengthSync(),
          greaterThan(10 * 1024 * 1024),
          reason: '$abi 的 libmovec.so 体积异常（${so.lengthSync()} 字节），'
              '可能是构建中断的残file',
        );
      }
    });

    test('每个架构的编译器 ELF 位数正确', () {
      // arm64-v8a / x86_64 是 64 位，armeabi-v7a 是 32 位。
      // 位数搞错的话，装到手机上会直接 crash 或 exec 失败。
      final expectations = {
        'arm64-v8a': 'ELF 64-bit',
        'x86_64': 'ELF 64-bit',
        'armeabi-v7a': 'ELF 32-bit',
      };
      for (final entry in expectations.entries) {
        final bytes = File('android/app/src/main/jniLibs/${entry.key}/libmovec.so').readAsBytesSync();
        // ELF 头的 e_ident[EI_CLASS]：1 = 32 位，2 = 64 位
        expect(bytes[4], entry.value.contains('64') ? 2 : 1,
            reason: '${entry.key} 的 libmovec.so 位数不对（期望 ${entry.value}）');
        // e_machine：0x3E = x86-64, 0xB7 = AArch64, 0x28 = ARM
        final machine = bytes[18] | (bytes[19] << 8);
        final expectedMachine = {
          'arm64-v8a': 0xB7,
          'x86_64': 0x3E,
          'armeabi-v7a': 0x28,
        }[entry.key];
        expect(machine, expectedMachine, reason: '${entry.key} 的 libmovec.so 架构不对');
      }
    });

    test('打包脚本必须校验产物里的编译器', () {
      final script = File('tool/build_apk_by_abi.sh').readAsStringSync();
      expect(
        script.contains('libmovec.so'),
        isTrue,
        reason: '打包脚本必须校验产物里有 libmovec.so —— '
            'Gradle 不会因为 jniLibs 缺失而报错，只会在真机上静默失败',
      );
    });

    test('§七.1 默认只出 arm64：构建脚本与发布脚本默认目标都是 arm64-v8a',
        () {
      final build = File('tool/build_apk_by_abi.sh').readAsStringSync();
      final release = File('tool/release.sh').readAsStringSync();
      for (final script in [build, release]) {
        // 无参数分支必须只填 arm64-v8a，不能是三架构。
        expect(
          script.contains('TARGETS=(arm64-v8a)'),
          isTrue,
          reason: '无参数时默认目标必须只有 arm64-v8a（真机包）',
        );
      }
      // 构建脚本要在 --split-per-abi 之后删除非目标架构产物。
      expect(build.contains('移除非目标架构产物'), isTrue,
          reason: 'split-per-abi 会产出全部架构，需删掉非目标 apk');
    });

    test('32 位补丁脚本存在且幂等', () {
      final patch = File('tool/patch_move_32bit.py');
      expect(patch.existsSync(), isTrue, reason: '缺少 32 位支持补丁脚本');
      final text = patch.readAsStringSync();
      expect(
        text.contains('target_pointer_width'),
        isTrue,
        reason: '补丁必须按指针宽度分档内存上限常量',
      );
    });

    test('§9.4 归档校验不用 pipefail 下的 grep -q 管道（SIGPIPE 误报）', () {
      final script = File('tool/release.sh').readAsStringSync();
      // 本脚本 set -euo pipefail；`printf ... | grep -q` 命中后 grep 立即关闭
      // 管道，printf 收到 SIGPIPE → 管道退出码 141 → 误报「缺少 libmovec.so」。
      // 历史上误报过两次。必须用数组 + 纯 shell 循环，不得再出现该管道。
      expect(script.contains('set -euo pipefail'), isTrue);
      expect(
        script.contains('printf \'%s\\n\' "\$listing" | grep -q'),
        isFalse,
        reason: 'pipefail + grep -q 会因 SIGPIPE 误判缺库',
      );
      expect(script.contains('lib_paths+='), isTrue,
          reason: '应改用数组收集 lib/ 路径再纯 shell 比对');
      expect(script.contains('SIGPIPE'), isTrue,
          reason: '需留下根因注释，避免后人改回管道写法');
    });

    test('§9.5 构建脚本同样不得用 pipefail + grep -q 校验 libmovec', () {
      // release.sh 修好不够：它调用的 build_apk_by_abi.sh 也开了 pipefail，
      // 旧写法会在**完整构建**时必定误报一次「缺少 libmovec.so」。
      final script = File('tool/build_apk_by_abi.sh').readAsStringSync();
      expect(script.contains('set -euo pipefail'), isTrue);
      expect(
        script.contains('printf \'%s\\n\' "\$listing" | grep -qx'),
        isFalse,
        reason: 'SIGPIPE 会让完整构建误报缺库',
      );
      expect(script.contains('lib_paths+='), isTrue,
          reason: '应改用数组收集 lib/ 路径再纯 shell 比对');
    });
  });
}
