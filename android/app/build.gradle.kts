import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ── 真实 release 签名（不再是 debug 签名）─────────────────────────────────
// key.properties 与 mizu-release.jks 不进版本库、不进源码交付包（见 .gitignore
// 与 tool/release.sh 的 -x 排除项），避免私钥随包分发。
// 首次拿到源码需在本机生成自己的 keystore 并写好 key.properties 才能出 release 包；
// 缺文件时明确 fail-closed 回退到「无签名配置」而不是偷偷用 debug key。
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}
val hasReleaseKeystore = keystorePropertiesFile.exists() &&
    keystoreProperties.getProperty("storeFile") != null &&
    file(keystoreProperties.getProperty("storeFile")).exists()

android {
    namespace = "com.mizu.mizu_wallet"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.mizu.mizu_wallet"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // 内置 Move 编译器（libmovec.so）分 arm64-v8a / x86_64 两份，
        // 每份约 25~29MB，放在 android/app/src/main/jniLibs/<abi>/。
        //
        // 架构过滤**不写在这里**，而是用 `flutter build apk --split-per-abi`：
        //   - ndk.abiFilters 只管 NDK 自编译产物，管不到插件带来的预编译 .so
        //     （jni / shared_preferences_android / path_provider_android 都带全架构库）；
        //   - Gradle 的 splits.abi 在**打包期**按 ABI 过滤所有 native 库，
        //     这是唯一能同时管住引擎库、插件库和 libmovec.so 的机制；
        //   - 且 Gradle 不允许 ndk.abiFilters 与 splits.abi 同时存在，
        //     Flutter 插件自身在非 split 模式下也会强行注入全架构 abiFilters
        //     （FlutterPlugin.kt: configureAbiWithoutSplits），手写必然冲突。
        // 切换架构见 tool/build_apk_by_abi.sh。

    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // 真实自签名证书：只有 keystore 齐全才用真实 release 签名。
            // 缺密钥时 signingConfig 为 null → Gradle 产出未签名包，构建脚本
            // 会明确报错，绝不再悄悄退回 debug key 冒充「已签名的 release 包」。
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    // ── 原生库必须解压到磁盘 ────────────────────────────────────────────
    //
    // AGP 8 默认 `extractNativeLibs=false`：原生库直接从 APK 里加载，
    // **不会**在 `applicationInfo.nativeLibraryDir` 下生成文件。
    //
    // 而内置 Move 编译器的工作方式是：
    //   1. Dart 侧 `File('${nativeLibraryDir}/libmovec.so').existsSync()` 判断有没有编译器；
    //   2. 再把它 exec 起来跑编译（Android 10+ 只允许从 lib 目录 exec）。
    //
    // 两者都要求 .so 以**真实文件**躺在磁盘上。
    // extractNativeLibs=false 时第 1 步永远返回 false →
    // 无论设备是 ARM64 还是 32 位，App 都报「当前 CPU 架构未随包分发 Move 编译器」。
    //
    // 用户在麒麟 990（ARM64）上就是这么遇到的：架构完全正确，
    // 但 APK 里 extractNativeLibs=false，编译器根本找不到。
    //
    // useLegacyPackaging = true → manifest 里 extractNativeLibs=true，
    // 代价是安装时多几十 MB 磁盘占用和一点安装耗时，换来编译器可用。
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // 原生签名器（SuiKeySigner）用到的密码学原语：Ed25519、Blake2b-256、
    // PBKDF2-HMAC-SHA512、HMAC-SHA512。
    //
    // 为什么不自己写：这段代码是全应用唯一产生签名的地方，手写 Ed25519
    // 点运算只要有一个进位写错，签出来的就是另一把钥匙签的 —— 而钱包
    // 出错没有"部分正确"这种状态。BouncyCastle 是 Android 上事实标准的
    // 实现，且 release 构建会用 R8 裁掉没用到的部分。
    implementation("org.bouncycastle:bcprov-jdk18on:1.79")
}
