package com.mizu.mizu_wallet

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterFragmentActivity() {
    private val secureChannel = "com.mizu.wallet/secure"
    private val moveChannel = "com.mizu.wallet/movec"
    private val bioChannel = "com.mizu.wallet/biometric"
    private val integrityChannel = "com.mizu.wallet/integrity"
    private val signerChannel = "com.mizu.wallet/signer"

    /// 同一时刻只允许一个生物识别流程（系统 Prompt 本身也是单实例）。
    private var bioPending: MethodChannel.Result? = null
    private val bioExecutor: Executor = Executor { block -> runOnUiThread(block) }

    /// KeyStore 的密钥生成/读取放在这个线程上做。
    ///
    /// 首次生成 AES-256 密钥在低端机上要几百毫秒，写在主线程会直接卡住
    /// 界面 —— 用户看到的就是「点了开关，屏幕没反应」，然后才弹指纹框。
    private val bioWork: Executor = Executors.newSingleThreadExecutor()
    private var bioPreparing = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, secureChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecureFlag" -> {
                        val secure = call.argument<Boolean>("secure") ?: false
                        runOnUiThread {
                            if (secure) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 生物识别密钥托管（2026-11-08）───────────────────────────────
        //
        // 旧做法：把解锁密码*明文*写进 FlutterSecureStorage，指纹只是
        // 「先校验一下、再把明文读出来」的一层 UI 门禁。拿到应用数据目录
        // （root / 调试构建 / 有漏洞的备份通道）密码就是明文。
        //
        // 现在：密码用 AndroidKeyStore 里的一把 AES-256-GCM 密钥加密，这把
        // 密钥带 setUserAuthenticationRequired(true) —— 每次解密都必须把
        // Cipher 塞进 BiometricPrompt 的 CryptoObject 过认证，硬件层面拒绝
        // 未经生物识别的使用；同时 setInvalidatedByBiometricEnrollment(true)
        // 让「后来录入的指纹」永久作废旧密钥（防止有人偷偷加一枚自己的手指）。
        //
        // 不支持强生物识别的设备由 Dart 侧降级，这里不猜。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, bioChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "available" -> result.success(biometricAvailable())
                        "delete" -> {
                            val id = call.argument<String>("id")
                            if (id == null) {
                                result.error("BIO_ARG", "missing id", null)
                            } else {
                                deleteBioKey(id)
                                result.success(null)
                            }
                        }
                        "seal" -> {
                            val id = call.argument<String>("id")
                            val secret = call.argument<String>("secret")
                            if (id == null || secret == null) {
                                result.error("BIO_ARG", "missing id/secret", null)
                            } else {
                                sealSecret(
                                    id, secret,
                                    call.argument<String>("title") ?: "Mizu",
                                    call.argument<String>("subtitle") ?: "",
                                    result,
                                )
                            }
                        }
                        "open" -> {
                            val id = call.argument<String>("id")
                            val sealed = call.argument<String>("sealed")
                            if (id == null || sealed == null) {
                                result.error("BIO_ARG", "missing id/sealed", null)
                            } else {
                                openSecret(
                                    id, sealed,
                                    call.argument<String>("title") ?: "Mizu",
                                    call.argument<String>("subtitle") ?: "",
                                    result,
                                )
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Throwable) {
                    result.error("BIO_UNEXPECTED", e.message ?: e.javaClass.simpleName, null)
                }
            }

        // ── 设备完整性检测（2026-11-08）─────────────────────────────────
        //
        // 说明清楚：root / 越狱设备上，这个检测本身就可能被 hook 掉，
        // 所以它**不是**安全保证，只是一道"让正常用户知道自己处境"的提示，
        // 以及给高风险操作（导出助记词）加一道闸。
        //
        // 真正被 root 的设备上，前面那些 Keystore / 图案密钥保护都可以被绕过
        // —— 因为攻击者掌握了操作系统。这里能做的是：如实告知 + 关闭那些
        // "看起来安全其实已失效"的便利功能。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, integrityChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scan" -> Thread {
                        val data = try {
                            scanIntegrity()
                        } catch (e: Throwable) {
                            mapOf(
                                "level" to 0,
                                "signals" to emptyList<String>(),
                                "error" to (e.message ?: e.javaClass.simpleName),
                            )
                        }
                        runOnUiThread { result.success(data) }
                    }.start()
                    else -> result.notImplemented()
                }
            }

        // ── 原生签名器（2026-11-08）─────────────────────────────────────
        //
        // 私钥只在原生进程内存里，签名也在原生完成。Dart 侧拿到的只有
        // 97 字节的序列化签名 —— 没有私钥、没有种子、也没有助记词。
        //
        // 为什么必须这么做：Dart 的 String 不可变，擦不掉。旧链路每次签名
        // 都把助记词解到主 isolate 的堆上，签完留在那里等 GC。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, signerChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "available" -> result.success(true)
                        "load" -> {
                            val key = call.argument<ByteArray>("key")
                            if (key == null || key.size != 32) {
                                result.error("SIGNER_ARG", "key must be 32 bytes", null)
                            } else {
                                result.success(SuiKeySigner.loadKey(key))
                                // 传进来的那份立刻擦掉，别在 JVM 堆里留第二份。
                                java.util.Arrays.fill(key, 0.toByte())
                            }
                        }
                        "signTransaction" -> {
                            val bytes = call.argument<ByteArray>("bytes")
                            if (bytes == null) {
                                result.error("SIGNER_ARG", "missing bytes", null)
                            } else {
                                result.success(SuiKeySigner.signTransaction(bytes))
                            }
                        }
                        "signPersonalMessage" -> {
                            val bytes = call.argument<ByteArray>("bytes")
                            if (bytes == null) {
                                result.error("SIGNER_ARG", "missing bytes", null)
                            } else {
                                result.success(SuiKeySigner.signPersonalMessage(bytes))
                            }
                        }
                        "wipe" -> {
                            SuiKeySigner.wipe()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Throwable) {
                    result.error("SIGNER_FAILED", e.message ?: e.javaClass.simpleName, null)
                }
            }

        // 内嵌 Move 编译器：原生库目录可执行（Android 10+ 只允许从 lib 目录 exec），
        // 工作目录放在 filesDir 下，卸载即清理。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, moveChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "paths" -> result.success(
                        mapOf(
                            "lib" to applicationInfo.nativeLibraryDir,
                            "files" to filesDir.absolutePath,
                            "abis" to android.os.Build.SUPPORTED_ABIS.toList(),
                            // Move 虚拟机运行时的 64 位指针宽度限制已在
                            // tool/patch_move_32bit.py 里解除，32 位也能内置编译器，
                            // 所以这里只报告设备支持哪些 ABI，由 Dart 侧判断包对不对。
                            "is64" to android.os.Build.SUPPORTED_64_BIT_ABIS.isNotEmpty(),
                        )
                    )

                    // 定位可执行的编译器二进制。
                    //
                    // 为什么不能只靠 Dart 侧拼 `nativeLibraryDir/libmovec.so`：
                    // AGP 8 默认 extractNativeLibs=false，原生库直接从 APK 加载，
                    // 磁盘上**没有**这个文件 → 永远找不到 → 报「当前 CPU 架构未随包
                    // 分发 Move 编译器」（用户在麒麟 990 上就是这么遇到的，
                    // 架构完全正确，是打包配置问题）。
                    //
                    // 现在 manifest 里已设 extractNativeLibs=true，.so 会解压到
                    // nativeLibraryDir/<abi>/。这里再兜一层：万一某个厂商 ROM
                    // 行为不一致，直接从 APK 的 assets 里把编译器抠出来写到
                    // filesDir，保证一定能 exec。
                    "compiler" -> {
                        try {
                            result.success(locateCompiler())
                        } catch (e: Exception) {
                            result.error("COMPILER_LOCATE_FAILED", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    // ── 设备完整性：检测实现 ────────────────────────────────────────────
    //
    // 强调一次：这不是安全边界。root 设备上这个函数本身就可能被 hook，
    // 返回值可能是伪造的"干净"。它只解决两个现实问题：
    //   1. 让正常用户知道自己处在一个"之前的保护可能已失效"的环境；
    //   2. 给导出助记词这类不可逆操作加一道闸。

    private fun scanIntegrity(): Map<String, Any> {
        val signals = mutableListOf<String>()

        // 1) su 二进制：root 最直接的标志
        val suPaths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su", "/su/bin/su",
            "/data/local/su", "/data/local/bin/su", "/data/local/xbin/su",
            "/system/sd/xbin/su", "/system/bin/failsafe/su", "/system/xbin/daemonsu",
            "/system/app/Superuser.apk",
        )
        if (suPaths.any { canSee(it) }) signals.add("su_binary")

        // 2) Magisk 的工作目录
        val magiskPaths = listOf(
            "/sbin/.magisk", "/data/adb/magisk", "/data/adb/modules",
            "/cache/.disable_magisk", "/debug_ramdisk/.magisk",
        )
        if (magiskPaths.any { canSee(it) }) signals.add("magisk")

        // 3) 系统属性（一次 getprop 全读，避免十几次进程启动）
        val props = systemProps()
        if (props.contains("[ro.debuggable]: [1]")) signals.add("debuggable_boot")
        if (props.contains("[ro.secure]: [0]")) signals.add("insecure_boot")
        if (props.contains("[ro.build.tags]: [test-keys]")) signals.add("test_keys")

        // 4) 本进程的映射表里有没有注入痕迹
        val maps = try {
            File("/proc/self/maps").readText()
        } catch (_: Throwable) {
            ""
        }
        if (maps.contains("frida", ignoreCase = true)) signals.add("frida_injected")
        if (maps.contains("xposed", ignoreCase = true) ||
            maps.contains("lsposed", ignoreCase = true)
        ) {
            signals.add("xposed_injected")
        }
        if (maps.contains("magisk", ignoreCase = true)) signals.add("magisk_injected")

        // 5) 常见 hook 框架的落地文件
        if (canSee("/data/local/tmp/frida-server") || canSee("/data/local/tmp/re.frida.server")) {
            signals.add("frida_server")
        }
        if (canSee("/system/framework/XposedBridge.jar") || canSee("/data/adb/lspd")) {
            signals.add("xposed")
        }

        // 6) Frida 默认监听端口
        if (portOpen(27042) || portOpen(27043)) signals.add("frida_port")

        // 7) 装了 root 管理器
        val rootManagers = listOf(
            "com.topjohnwu.magisk",
            "me.weishu.kernelsu",
            "eu.chainfire.supersu",
            "com.koushikdutta.superuser",
            "com.noshufou.android.su",
        )
        if (rootManagers.any { isInstalled(it) }) signals.add("root_manager")

        // 分级：有 root / 注入迹象 = 2；只有可疑配置 = 1；干净 = 0
        val severe = setOf(
            "su_binary", "magisk", "frida_injected", "xposed_injected",
            "magisk_injected", "frida_server", "xposed", "frida_port", "root_manager",
        )
        val level = when {
            signals.any { it in severe } -> 2
            signals.isNotEmpty() -> 1
            else -> 0
        }
        return mapOf(
            "level" to level,
            "signals" to signals,
            "device" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    /// 路径是否可见。
    ///
    /// 不用 `canRead()`：root 设备上常见「文件存在但不可读」，
    /// 而「存在」本身才是要判定的信号。
    private fun canSee(path: String): Boolean = try {
        File(path).exists()
    } catch (_: Throwable) {
        false
    }

    private fun systemProps(): String = try {
        val process = Runtime.getRuntime().exec(arrayOf("getprop"))
        val text = process.inputStream.bufferedReader().use { it.readText() }
        process.destroy()
        text
    } catch (_: Throwable) {
        ""
    }

    private fun portOpen(port: Int): Boolean = try {
        java.net.Socket().use {
            it.connect(java.net.InetSocketAddress("127.0.0.1", port), 200)
        }
        true
    } catch (_: Throwable) {
        false
    }

    private fun isInstalled(pkg: String): Boolean = try {
        packageManager.getPackageInfo(pkg, 0)
        true
    } catch (_: Throwable) {
        false
    }

    // ── 生物识别密钥：实现细节 ──────────────────────────────────────────

    /// 设备是否具备「强生物识别 + 已设锁屏」。
    ///
    /// 两个条件缺一不可：没有锁屏时 KeyStore 无法把密钥绑到用户认证上；
    /// 只有 BIOMETRIC_WEAK（部分屏下指纹/2D 人脸）时不接受 —— 钱包的
    /// 解密密钥不该交给可被照片骗过的传感器。
    private fun biometricAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return false
        return try {
            val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            if (!keyguard.isDeviceSecure) {
                false
            } else {
                BiometricManager.from(this)
                    .canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) ==
                    BiometricManager.BIOMETRIC_SUCCESS
            }
        } catch (_: Throwable) {
            false
        }
    }

    /// KeyStore 别名：地址经 SHA-256 后取前 8 字节，避免非法字符与长度问题。
    private fun bioAliasFor(id: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(id.toByteArray(Charsets.UTF_8))
        return "mizu_bio_" + digest.take(8).joinToString("") { "%02x".format(it) }
    }

    /// 取出（必要时生成）绑定用户认证的 AES 密钥。
    ///
    /// [create] = false 时找不到就返回 null —— 密钥可能已因「录入新指纹」
    /// 被系统删除，这种情况必须让上层知道，而不是悄悄新建一把空密钥。
    private fun bioKey(alias: String, create: Boolean): SecretKey? {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keyStore.getEntry(alias, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey
        if (!create) return null

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            // 每次使用都必须过生物识别（timeout=0 表示「本次会话不缓存认证」）。
            .setUserAuthenticationRequired(true)
            // 新录入指纹 → 旧密钥永久失效。防止有人拿到解锁的手机后
            // 加一枚自己的手指，从此长期能解。
            .setInvalidatedByBiometricEnrollment(true)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // 30+ 必须显式声明认证类型与有效期；0 = 每次都要认证。
            builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        }

        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun deleteBioKey(id: String) {
        try {
            KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                .deleteEntry(bioAliasFor(id))
        } catch (_: Throwable) {
            // 删除失败不影响可用性：密钥要么本来不存在，要么下次 open 会报失效。
        }
    }

    private fun promptInfo(title: String, subtitle: String): BiometricPrompt.PromptInfo {
        val builder = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        if (subtitle.isNotEmpty()) builder.setSubtitle(subtitle)
        // androidx 1.1.0 要求：只用生物识别时必须给一个取消按钮文案。
        builder.setNegativeButtonText("取消")
        return builder.build()
    }

    /// 用「必须过指纹」的密钥加密 [secret]，结果格式为 base64([ivLen][iv][ct])。
    private fun sealSecret(
        id: String,
        secret: String,
        title: String,
        subtitle: String,
        result: MethodChannel.Result,
    ) {
        if (bioPending != null || bioPreparing) {
            result.error("BIO_BUSY", "another biometric prompt is running", null)
            return
        }
        val alias = bioAliasFor(id)
        // 先在后台把密钥和 Cipher 准备好，再回主线程弹系统认证。
        bioPreparing = true
        bioWork.execute {
            var failure: String? = null
            var cipher: Cipher? = null
            try {
                val key = bioKey(alias, create = true)
                if (key == null) {
                    failure = "keystore key unavailable"
                } else {
                    val fresh = Cipher.getInstance("AES/GCM/NoPadding")
                    fresh.init(Cipher.ENCRYPT_MODE, key)
                    cipher = fresh
                }
            } catch (e: Throwable) {
                failure = e.message ?: "key unavailable"
                cipher = null
            }
            runOnUiThread {
                bioPreparing = false
                // 后台准备期间 Activity 可能已经关了：此时再弹指纹框会直接崩。
                if (isFinishing || isDestroyed) {
                    result.error("BIO_CANCELLED", "activity destroyed", null)
                    return@runOnUiThread
                }
                val active = cipher
                if (active == null) {
                    result.error("BIO_KEY", failure ?: "key unavailable", null)
                    return@runOnUiThread
                }
                showSealPrompt(active, secret, title, subtitle, result)
            }
        }
    }

    /// 真正的系统认证 + 加密。必须在主线程调用。
    private fun showSealPrompt(
        cipher: Cipher,
        secret: String,
        title: String,
        subtitle: String,
        result: MethodChannel.Result,
    ) {
        bioPending = result
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                val done = bioPending ?: return
                bioPending = null
                try {
                    val active = auth.cryptoObject?.cipher ?: cipher
                    val plaintext = secret.toByteArray(Charsets.UTF_8)
                    val cipherText = active.doFinal(plaintext)
                    val iv = active.iv
                    val packed = ByteArray(1 + iv.size + cipherText.size)
                    packed[0] = iv.size.toByte()
                    System.arraycopy(iv, 0, packed, 1, iv.size)
                    System.arraycopy(cipherText, 0, packed, 1 + iv.size, cipherText.size)
                    done.success(Base64.encodeToString(packed, Base64.NO_WRAP))
                } catch (e: Throwable) {
                    done.error("BIO_SEAL_FAILED", e.message ?: "seal failed", null)
                }
            }

            override fun onAuthenticationError(code: Int, message: CharSequence) {
                val done = bioPending ?: return
                bioPending = null
                val cancelled = code == BiometricPrompt.ERROR_USER_CANCELED ||
                    code == BiometricPrompt.ERROR_NEGATIVE_BUTTON ||
                    code == BiometricPrompt.ERROR_CANCELED
                done.error(if (cancelled) "BIO_CANCELLED" else "BIO_ERROR", message.toString(), code)
            }

            override fun onAuthenticationFailed() {
                // 单次不匹配不终止流程：系统会提示重试，用户仍可继续。
            }
        }

        try {
            BiometricPrompt(this, bioExecutor, callback)
                .authenticate(promptInfo(title, subtitle), BiometricPrompt.CryptoObject(cipher))
        } catch (e: Throwable) {
            bioPending = null
            result.error("BIO_PROMPT", e.message ?: "prompt failed", null)
        }
    }

    /// 认证通过后用绑定密钥解开 [sealed]。
    private fun openSecret(
        id: String,
        sealed: String,
        title: String,
        subtitle: String,
        result: MethodChannel.Result,
    ) {
        if (bioPending != null || bioPreparing) {
            result.error("BIO_BUSY", "another biometric prompt is running", null)
            return
        }
        val alias = bioAliasFor(id)
        // 解锁路径每次都要读 KeyStore，同样不放主线程。
        bioPreparing = true
        bioWork.execute {
            var code: String? = null
            var message = ""
            var cipher: Cipher? = null
            var payload: ByteArray? = null
            try {
                val key = bioKey(alias, create = false)
                if (key == null) {
                    code = "BIO_KEY_MISSING"
                    message = "key not found"
                } else {
                    val packed = Base64.decode(sealed, Base64.NO_WRAP)
                    val ivLength = if (packed.size >= 2) packed[0].toInt() and 0xFF else 0
                    if (packed.size < 2 || ivLength <= 0 || 1 + ivLength > packed.size) {
                        code = "BIO_CORRUPT"
                        message = "malformed payload"
                    } else {
                        val iv = packed.copyOfRange(1, 1 + ivLength)
                        payload = packed.copyOfRange(1 + ivLength, packed.size)
                        val fresh = Cipher.getInstance("AES/GCM/NoPadding")
                        fresh.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
                        cipher = fresh
                    }
                }
            } catch (e: KeyPermanentlyInvalidatedException) {
                code = "BIO_KEY_INVALIDATED"
                message = "key invalidated by enrollment"
            } catch (e: Throwable) {
                code = "BIO_KEY"
                message = e.message ?: "key unavailable"
            }
            runOnUiThread {
                bioPreparing = false
                if (isFinishing || isDestroyed) {
                    result.error("BIO_CANCELLED", "activity destroyed", null)
                    return@runOnUiThread
                }
                val active = cipher
                val body = payload
                if (code != null || active == null || body == null) {
                    result.error(code ?: "BIO_KEY", message, null)
                    return@runOnUiThread
                }
                showOpenPrompt(active, body, title, subtitle, result)
            }
        }
    }

    /// 系统认证 + 解密。必须在主线程调用。
    private fun showOpenPrompt(
        cipher: Cipher,
        cipherText: ByteArray,
        title: String,
        subtitle: String,
        result: MethodChannel.Result,
    ) {
        bioPending = result
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                val done = bioPending ?: return
                bioPending = null
                try {
                    val active = auth.cryptoObject?.cipher ?: cipher
                    done.success(String(active.doFinal(cipherText), Charsets.UTF_8))
                } catch (e: Throwable) {
                    // AEAD 校验失败：密钥换了或密文被改过。绝不当成「密码为空」。
                    done.error("BIO_DECRYPT_FAILED", e.message ?: "decrypt failed", null)
                }
            }

            override fun onAuthenticationError(code: Int, message: CharSequence) {
                val done = bioPending ?: return
                bioPending = null
                val cancelled = code == BiometricPrompt.ERROR_USER_CANCELED ||
                    code == BiometricPrompt.ERROR_NEGATIVE_BUTTON ||
                    code == BiometricPrompt.ERROR_CANCELED
                done.error(if (cancelled) "BIO_CANCELLED" else "BIO_ERROR", message.toString(), code)
            }

            override fun onAuthenticationFailed() {}
        }

        try {
            BiometricPrompt(this, bioExecutor, callback)
                .authenticate(promptInfo(title, subtitle), BiometricPrompt.CryptoObject(cipher))
        } catch (e: Throwable) {
            bioPending = null
            result.error("BIO_PROMPT", e.message ?: "prompt failed", null)
        }
    }

    /// Activity 销毁时把挂起的调用明确失败掉，否则 Dart 侧会永远等待。
    override fun onDestroy() {
        bioPending?.error("BIO_CANCELLED", "activity destroyed", null)
        bioPending = null
        bioPreparing = false
        super.onDestroy()
    }

    /**
     * 找到（或释放出）可执行的 Move 编译器二进制。
     *
     * 返回绝对路径；找不到返回 null。
     */
    private fun locateCompiler(): String? {
        // 1) 已解压的原生库目录（extractNativeLibs=true 时的正常路径）
        val nativeDir = applicationInfo.nativeLibraryDir
        val direct = File(nativeDir, "libmovec.so")
        if (direct.exists() && direct.canExecute()) return direct.absolutePath

        // 2) 兜底：从 APK 的 lib/<abi>/ 里把编译器抠到 filesDir
        val abi = android.os.Build.SUPPORTED_ABIS.firstOrNull { abi ->
            try {
                assets.open("lib/$abi/libmovec.so").close()
                true
            } catch (_: Exception) {
                false
            }
        } ?: return null

        val outDir = File(filesDir, "movec")
        if (!outDir.exists()) outDir.mkdirs()
        val out = File(outDir, "libmovec.so")
        if (!out.exists() || out.length() == 0L) {
            assets.open("lib/$abi/libmovec.so").use { input ->
                out.outputStream().use { output -> input.copyTo(output) }
            }
        }
        out.setExecutable(true, false)
        return if (out.exists() && out.canExecute()) out.absolutePath else null
    }
}
