"""读取 Cetus 池子的链上元数据，生成 `raw/pool_meta.json`。

`build_market_json.py` 需要知道每个池子「哪一边是 meme / 精度多少 / 池子
现在有多少余额 / 费率多少」，这些全部能从链上对象读出来，不靠猜：

- `Pool.contents.json` 里的 `coin_a` / `coin_b` 是两个币的**原始余额**（u64）；
- `fee_rate` 是 1e6 分母的定点数（`2500` = 0.25%），本脚本换算成 bps；
- 币种类型在对象 `type` 的泛型参数里（`Pool<CoinA, CoinB>`）；
- 精度与总量来自 `coinMetadata`。

用法：
    python3 tool/onchain/fetch_pool_meta.py
输出：
    tool/onchain/raw/pool_meta.json
"""
import json
import os
import urllib.request

URL = "https://graphql.mainnet.sui.io/graphql"

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "raw")
OUT = os.path.join(RAW, "pool_meta.json")

# 池子 id → 展示用符号。顺序不重要，符号只是给人看的。
POOLS = {
    "0x52291350afb5c6b4e3a66129e454793b23eb1aad02fa8be665a8669648a1c627": "FASTMOON",
    "0xdcd97bb5d843844a6debf28b774488f20d46bc645ac0afbb6f1ebb8d38a9e19b": "JACKSON",
    "0xd6918afa64d432b84b48088d165b0dda0b7459463a7d66365f7ff890cae22d2d": "LOFI",
    "0xb785e6eed355c1f8367c06d2b0cb9303ab167f8359a129bb003891ee54c6fce0": "HIPPO",
    "0x763f63cbada3a932c46972c6c6dcf1abd8a9a73331908a1d7ef24c2232d85520": "NS",
}

Q_OBJECT = """query($a: SuiAddress!) {
  object(address: $a) { asMoveObject { contents { type { repr } json } } }
}"""

Q_META = """query($t: String!) {
  coinMetadata(coinType: $t) { symbol name decimals supply }
}"""


def gql(query, variables):
    body = json.dumps({"query": query, "variables": variables}).encode()
    req = urllib.request.Request(
        URL, data=body, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


def split_type(repr):
    """`Pool<A, B>` → [A, B]，按顶层逗号切（类型本身也可能带泛型）。"""
    inner = repr[repr.index("<") + 1: repr.rindex(">")]
    parts, cur, depth = [], "", 0
    for ch in inner:
        if ch == "<":
            depth += 1
        if ch == ">":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append(cur.strip())
            cur = ""
        else:
            cur += ch
    parts.append(cur.strip())
    return parts


def main():
    meta, rows = {}, []
    for pool_id, sym in POOLS.items():
        try:
            d = gql(Q_OBJECT, {"a": pool_id})
            obj = d["data"]["object"]["asMoveObject"]["contents"]
            json_ = obj["json"]
            types = split_type(obj["type"]["repr"])
            decs = []
            for t in types:
                m = gql(Q_META, {"t": t})["data"]["coinMetadata"]
                if not m:
                    raise RuntimeError(f"no metadata for {t}")
                meta[t] = {
                    "symbol": m["symbol"],
                    "name": m["name"],
                    "decimals": m["decimals"],
                    "supply": m["supply"],
                }
                decs.append(m["decimals"])
            rows.append({
                "pool": pool_id,
                "sym": sym,
                "a": types[0],
                "b": types[1],
                "ra": int(json_["coin_a"]),
                "rb": int(json_["coin_b"]),
                # fee_rate 分母是 1e6；bps 分母是 1e4，所以除以 100。
                "fee": int(json_["fee_rate"]) // 100,
            })
            print(f"  {sym:10} {meta[types[0]]['symbol']}/{meta[types[1]]['symbol']}"
                  f"  dec={decs}  fee={int(json_['fee_rate']) // 100}bps")
        except Exception as e:
            print(f"  {sym:10} ERR {e}")

    os.makedirs(RAW, exist_ok=True)
    json.dump({"meta": meta, "rows": rows}, open(OUT, "w"), ensure_ascii=False, indent=1)
    print(f"{OUT}  {len(rows)} pools  {len(meta)} coins")


if __name__ == "__main__":
    main()
