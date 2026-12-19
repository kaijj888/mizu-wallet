package com.mizu.mizu_wallet;

import java.nio.charset.StandardCharsets;

public class Verify {
    static int fail = 0;

    static void check(String name, String actual, String expected) {
        boolean ok = expected.equals(actual);
        System.out.println((ok ? "PASS " : "FAIL ") + name);
        if (!ok) {
            System.out.println("  expected: " + expected);
            System.out.println("  actual  : " + actual);
            fail++;
        }
    }

    static byte[] unhex(String s) {
        byte[] out = new byte[s.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(s.substring(i * 2, i * 2 + 2), 16);
        }
        return out;
    }

    public static void main(String[] args) {
        String mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

        String addr = SuiKeySigner.load(mnemonic);
        check("address", addr, "0x5e93a736d04fbb25737aa40bee40171ef79f65fae833749e3c089fe7cc2161f1");
        check("ready", String.valueOf(SuiKeySigner.ready()), "true");

        // 交易签名
        byte[] tx = unhex("030a11181f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ff060d141b222930373e454c535a61686f767d848b9299a0a7aeb5bc");
        check("tx signature", SuiKeySigner.signTransaction(tx),
                "ADUO1jXPoXWrxzYuROZdRUCSJslqdjX+ITY1Vut5x2MJFMPskXhIOGQ45rSpxIPiOTHcS4iWi99rzYFALte9RgOQC02B7s6j3y90sUIAxPTPP0mvrKemNP/Sz2/4K9rs8g==");

        // 个人消息签名（入参是原始字节，内部做 BCS vector<u8>）
        check("personal signature",
                SuiKeySigner.signPersonalMessage("Mizu native signer vector".getBytes(StandardCharsets.UTF_8)),
                "AM629TOWM74zEpAlXGvxyK9M3rzGLOPl9RXVfxa9yGnqZo50Rf8clBlHLOtNMGsr5avfY+CesQ2xAK8bvILuwwOQC02B7s6j3y90sUIAxPTPP0mvrKemNP/Sz2/4K9rs8g==");

        // 公钥
        byte[] seed = SuiKeySigner.slip10(SuiKeySigner.bip39Seed(mnemonic), new int[]{44|0x80000000, 784|0x80000000, 0x80000000, 0x80000000, 0x80000000});
        check("seed", SuiKeySigner.hex(seed), "8869cb07178bf67e08d7c4abdf45487dbf379c9a452fcec2836854bf4a3d29b0");
        check("public key", SuiKeySigner.hex(new org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters(seed, 0).generatePublicKey().getEncoded()),
                "900b4d81eecea3df2f74b14200c4f4cf3f49afaca7a634ffd2cf6ff82bdaecf2");

        // 上锁后必须签不出来
        SuiKeySigner.wipe();
        check("no session after wipe", String.valueOf(SuiKeySigner.ready()), "false");
        boolean threw = false;
        try {
            SuiKeySigner.signTransaction(tx);
        } catch (IllegalStateException e) {
            threw = true;
        }
        check("sign after wipe throws", String.valueOf(threw), "true");

        System.out.println(fail == 0 ? "ALL OK" : ("FAILURES=" + fail));
        if (fail != 0) System.exit(1);
    }
}
