package com.mizu.mizu_wallet;

import org.bouncycastle.crypto.digests.Blake2bDigest;
import org.bouncycastle.crypto.digests.SHA512Digest;
import org.bouncycastle.crypto.generators.PKCS5S2ParametersGenerator;
import org.bouncycastle.crypto.macs.HMac;
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters;
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters;
import org.bouncycastle.crypto.params.KeyParameter;
import org.bouncycastle.crypto.signers.Ed25519Signer;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.text.Normalizer;
import java.util.Arrays;

/**
 * Sui 的 Ed25519 签名器（纯 JVM，不依赖任何 android.* 类）。
 *
 * <p>为什么要它：Dart 的 {@code String} 不可变、无法主动清零。旧链路是
 * 「解 vault → 得到助记词字符串 → 派生私钥 → 签名」，于是每次签名都会在
 * Dart 堆里留下一份擦不掉的助记词。
 *
 * <p>现在：助记词只进原生一次（{@link #load}），派生出的 32 字节种子存在
 * 这个类的静态数组里，签名在原生完成，Dart 侧只拿到签名字节。种子可以、
 * 也会被 {@link #wipe()} 覆写成 0。
 *
 * <p>算法与 sui_dart 逐字节一致（已用参考向量交叉验证）：
 * <ul>
 *   <li>BIP39 种子 = PBKDF2-HMAC-SHA512(NFKD(助记词), "mnemonic", 2048, 64)</li>
 *   <li>SLIP-0010 ed25519 硬化派生 m/44'/784'/0'/0'/0'</li>
 *   <li>地址 = blake2b-256(0x00 || 公钥)，前 32 字节</li>
 *   <li>待签摘要 = blake2b-256([scope, 0, 0] || 消息)，PersonalMessage 先做 BCS vector&lt;u8&gt;</li>
 *   <li>序列化签名 = base64(0x00 || sig64)</li>
 * </ul>
 */
public final class SuiKeySigner {

    private static final int HARDENED = 0x80000000;

    /** Sui 的派生路径：m/44'/784'/0'/0'/0' */
    private static final int[] DEFAULT_PATH = {
            44 | HARDENED, 784 | HARDENED, 0 | HARDENED, 0 | HARDENED, 0 | HARDENED,
    };

    private static final int SCOPE_TRANSACTION_DATA = 0;
    private static final int SCOPE_PERSONAL_MESSAGE = 3;

    /** 会话密钥：解锁期间常驻，上锁时 {@link #wipe()} 覆写。 */
    private static byte[] sessionSeed;

    /** 本会话对应的公钥（32 字节），供 Dart 侧核对地址。 */
    private static byte[] sessionPubKey;

    /** 本会话对应的 Sui 地址。 */
    private static String sessionAddress;

    private SuiKeySigner() {}

    // ── 对外 API ────────────────────────────────────────────────────────

    /**
     * 用助记词建立会话：派生种子与公钥，返回地址。
     *
     * <p>助记词字符串在本方法结束后不再被持有；调用方（Dart）应当随后丢弃
     * 自己的那份引用。
     */
    public static synchronized String load(String mnemonic) {
        String normalized = normalizeMnemonic(mnemonic);
        byte[] seed = bip39Seed(normalized);
        byte[] key = slip10(seed, DEFAULT_PATH);
        // 种子用完立刻擦掉：真正需要长期持有的只有派生出的私钥。
        Arrays.fill(seed, (byte) 0);
        try {
            return loadKey(key);
        } finally {
            Arrays.fill(key, (byte) 0);
        }
    }

    /**
     * 直接用 32 字节私钥建立会话。
     *
     * <p>正常路径走这里：Dart 在一次性 isolate 里完成 BIP39 + SLIP-0010，
     * 只把 32 字节私钥递过来 —— 助记词字符串因此从不需要跨进程传输，
     * 也不可能出现在原生侧的 heap 里。
     */
    public static synchronized String loadKey(byte[] key32) {
        if (key32 == null || key32.length != 32) {
            throw new IllegalArgumentException("key must be 32 bytes");
        }
        byte[] key = Arrays.copyOf(key32, 32);
        byte[] pub = publicKeyOf(key);
        wipe();
        sessionSeed = key;
        sessionPubKey = pub;
        sessionAddress = addressOf(pub);
        return sessionAddress;
    }

    /** 会话是否就绪。 */
    public static synchronized boolean ready() {
        return sessionSeed != null && sessionAddress != null;
    }

    public static synchronized String address() {
        return sessionAddress;
    }

    /** 公钥的 Sui 序列化形式（0x00 || pubkey）的 base64。 */
    public static synchronized String publicKeyBase64() {
        if (sessionPubKey == null) return null;
        byte[] sui = new byte[33];
        sui[0] = 0x00;
        System.arraycopy(sessionPubKey, 0, sui, 1, 32);
        return base64(sui);
    }

    /** 签一笔交易，返回 base64(0x00 || sig64)。 */
    public static synchronized String signTransaction(byte[] txBytes) {
        requireSession();
        byte[] digest = digestWithIntent(SCOPE_TRANSACTION_DATA, txBytes);
        return base64Signature(signDigest(digest));
    }

    /** 签一条个人消息（messageBytes 是原始 UTF-8 内容，不是 BCS 编码后的）。 */
    public static synchronized String signPersonalMessage(byte[] messageBytes) {
        requireSession();
        // BCS vector<u8>：ULEB128 长度前缀 + 原始字节
        byte[] bcs = bcsVectorU8(messageBytes);
        byte[] digest = digestWithIntent(SCOPE_PERSONAL_MESSAGE, bcs);
        return base64Signature(signDigest(digest));
    }

    /** 上锁/删除钱包时调用：把私钥在内存里覆写掉。 */
    public static synchronized void wipe() {
        if (sessionSeed != null) {
            Arrays.fill(sessionSeed, (byte) 0);
            sessionSeed = null;
        }
        if (sessionPubKey != null) {
            Arrays.fill(sessionPubKey, (byte) 0);
            sessionPubKey = null;
        }
        sessionAddress = null;
    }

    // ── 密码学原语 ──────────────────────────────────────────────────────

    private static void requireSession() {
        if (sessionSeed == null) {
            throw new IllegalStateException("no key loaded");
        }
    }

    /** BIP39 助记词规范化：小写、折叠空白、NFKD。 */
    static String normalizeMnemonic(String mnemonic) {
        String trimmed = mnemonic == null ? "" : mnemonic.trim();
        String collapsed = trimmed.replaceAll("\\s+", " ").toLowerCase();
        return Normalizer.normalize(collapsed, Normalizer.Form.NFKD);
    }

    /** BIP39 种子：PBKDF2-HMAC-SHA512(mnemonic, "mnemonic", 2048) → 64 字节。 */
    static byte[] bip39Seed(String normalizedMnemonic) {
        byte[] password = normalizedMnemonic.getBytes(StandardCharsets.UTF_8);
        byte[] salt = "mnemonic".getBytes(StandardCharsets.UTF_8);
        PKCS5S2ParametersGenerator gen = new PKCS5S2ParametersGenerator(new SHA512Digest());
        gen.init(password, salt, 2048);
        byte[] out = ((KeyParameter) gen.generateDerivedParameters(512)).getKey();
        Arrays.fill(password, (byte) 0);
        return out;
    }

    /** SLIP-0010 ed25519（全部硬化）派生。返回 32 字节私钥。 */
    static byte[] slip10(byte[] seed, int[] path) {
        byte[] master = hmacSha512("ed25519 seed".getBytes(StandardCharsets.UTF_8), seed);
        byte[] key = Arrays.copyOfRange(master, 0, 32);
        byte[] chain = Arrays.copyOfRange(master, 32, 64);
        Arrays.fill(master, (byte) 0);

        for (int index : path) {
            ByteArrayOutputStream data = new ByteArrayOutputStream(37);
            data.write(0x00);
            data.write(key, 0, key.length);
            int hardened = index | HARDENED;
            data.write((hardened >>> 24) & 0xff);
            data.write((hardened >>> 16) & 0xff);
            data.write((hardened >>> 8) & 0xff);
            data.write(hardened & 0xff);

            byte[] i = hmacSha512(chain, data.toByteArray());
            Arrays.fill(key, (byte) 0);
            key = Arrays.copyOfRange(i, 0, 32);
            chain = Arrays.copyOfRange(i, 32, 64);
            Arrays.fill(i, (byte) 0);
        }
        Arrays.fill(chain, (byte) 0);
        return key;
    }

    private static byte[] hmacSha512(byte[] key, byte[] data) {
        HMac mac = new HMac(new SHA512Digest());
        mac.init(new KeyParameter(key));
        mac.update(data, 0, data.length);
        byte[] out = new byte[64];
        mac.doFinal(out, 0);
        return out;
    }

    private static byte[] publicKeyOf(byte[] seed32) {
        Ed25519PrivateKeyParameters priv = new Ed25519PrivateKeyParameters(seed32, 0);
        return priv.generatePublicKey().getEncoded();
    }

    /** 地址 = 0x + hex(blake2b256(0x00 || 公钥))。 */
    static String addressOf(byte[] pub32) {
        byte[] input = new byte[33];
        input[0] = 0x00;
        System.arraycopy(pub32, 0, input, 1, 32);
        return "0x" + hex(blake2b256(input));
    }

    private static byte[] signDigest(byte[] digest32) {
        Ed25519Signer signer = new Ed25519Signer();
        signer.init(true, new Ed25519PrivateKeyParameters(sessionSeed, 0));
        signer.update(digest32, 0, digest32.length);
        return signer.generateSignature();
    }

    /** blake2b-256([scope, 0, 0] || message)。 */
    static byte[] digestWithIntent(int scope, byte[] message) {
        byte[] buf = new byte[3 + message.length];
        buf[0] = (byte) scope;
        buf[1] = 0x00; // IntentVersion::V0
        buf[2] = 0x00; // AppId::Sui
        System.arraycopy(message, 0, buf, 3, message.length);
        return blake2b256(buf);
    }

    static byte[] blake2b256(byte[] input) {
        Blake2bDigest digest = new Blake2bDigest(256);
        digest.update(input, 0, input.length);
        byte[] out = new byte[32];
        digest.doFinal(out, 0);
        return out;
    }

    /** BCS 的 vector&lt;u8&gt; 编码：ULEB128 长度 + 内容。 */
    static byte[] bcsVectorU8(byte[] data) {
        ByteArrayOutputStream out = new ByteArrayOutputStream(data.length + 2);
        int len = data.length;
        while (true) {
            int b = len & 0x7f;
            len >>>= 7;
            if (len == 0) {
                out.write(b);
                break;
            }
            out.write(b | 0x80);
        }
        out.write(data, 0, data.length);
        return out.toByteArray();
    }

    /**
     * Sui 的序列化签名 = flag(0x00) || sig(64) || 公钥(32)，共 97 字节。
     *
     * 公钥必须跟在签名后面：链上验签需要它，缺了就报 "Invalid signature"。
     */
    static String base64Signature(byte[] sig64) {
        byte[] out = new byte[1 + sig64.length + 32];
        out[0] = 0x00; // Ed25519 的标志位
        System.arraycopy(sig64, 0, out, 1, sig64.length);
        System.arraycopy(sessionPubKey, 0, out, 1 + sig64.length, 32);
        return base64(out);
    }

    /**
     * base64（标准字母表 + 尾部补位，无换行）。
     *
     * 不用 android.util.Base64：那会让整个类无法在普通 JVM 里跑单元测试，
     * 而这段代码是全应用唯一产生签名的地方 —— 不测等于不写。
     * 也避开 java.util.Base64（API 26+）以兼容低版本设备。
     */
    static String base64(byte[] data) {
        final char[] TABLE =
                "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toCharArray();
        StringBuilder sb = new StringBuilder((data.length + 2) / 3 * 4);
        int i = 0;
        while (i + 2 < data.length) {
            int n = ((data[i] & 0xff) << 16) | ((data[i + 1] & 0xff) << 8) | (data[i + 2] & 0xff);
            sb.append(TABLE[(n >>> 18) & 0x3f]);
            sb.append(TABLE[(n >>> 12) & 0x3f]);
            sb.append(TABLE[(n >>> 6) & 0x3f]);
            sb.append(TABLE[n & 0x3f]);
            i += 3;
        }
        int rest = data.length - i;
        if (rest == 1) {
            int n = (data[i] & 0xff) << 16;
            sb.append(TABLE[(n >>> 18) & 0x3f]);
            sb.append(TABLE[(n >>> 12) & 0x3f]);
            sb.append("==");
        } else if (rest == 2) {
            int n = ((data[i] & 0xff) << 16) | ((data[i + 1] & 0xff) << 8);
            sb.append(TABLE[(n >>> 18) & 0x3f]);
            sb.append(TABLE[(n >>> 12) & 0x3f]);
            sb.append(TABLE[(n >>> 6) & 0x3f]);
            sb.append('=');
        }
        return sb.toString();
    }

    static String hex(byte[] bytes) {
        StringBuilder sb = new StringBuilder(bytes.length * 2);
        for (byte b : bytes) {
            sb.append(Character.forDigit((b >> 4) & 0xf, 16));
            sb.append(Character.forDigit(b & 0xf, 16));
        }
        return sb.toString();
    }

}
