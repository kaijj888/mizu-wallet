"""从 Sui 主网 GraphQL 抓取真实 Swap 事件，作为打狗页的真实数据源。

为什么不用 DexScreener / GeckoTerminal：本项目所在网络只放行 Sui 官方
GraphQL（`graphql.mainnet.sui.io`）。既然只能走官方节点，那就直接从事件
流里把 K 线算出来 —— 反而比第三方快照更可信：每一根蜡烛都能追回到具体的
`SwapEvent`，`before_sqrt_price` / `after_sqrt_price` 就是那一刻的真实成交价。

用法：
    python3 tool/onchain/fetch_sui_swap.py --hours 3
输出：
    tool/onchain/raw/swaps.jsonl      命中的目标池子事件（逐条原始 JSON）
    tool/onchain/raw/cursor.json      断点续传游标
"""
import argparse, json, os, time, urllib.request
from collections import Counter

URL = "https://graphql.mainnet.sui.io/graphql"
CETUS = "0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb"
SWAP = f"{CETUS}::pool::SwapEvent"

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "raw")
os.makedirs(RAW, exist_ok=True)

# 目标池子：真实在 Cetus 上交易的 Sui meme。key 是 pool object id。
#
# 池子清单是按「Cetus 全链 SwapEvent 采样 → 按池子计数 → 剔除稳定币/ LST
# 交易对」选出来的，不是随手挑的：
#   FASTMOON 318 笔/2h、LOFI 140、JACKSON 215、NS 101、HIPPO 54。
# 原来的 SUITRUMP 4 小时只有 16 笔，1 分钟档 243 根里 227 根是补出来的
# 平线 —— 数据是真的，但用户看到的第一眼只会觉得「图是假的」，所以换掉。
TARGETS = {
    "0x52291350afb5c6b4e3a66129e454793b23eb1aad02fa8be665a8669648a1c627": "FASTMOON",
    "0xdcd97bb5d843844a6debf28b774488f20d46bc645ac0afbb6f1ebb8d38a9e19b": "JACKSON",
    "0xd6918afa64d432b84b48088d165b0dda0b7459463a7d66365f7ff890cae22d2d": "LOFI",
    "0xb785e6eed355c1f8367c06d2b0cb9303ab167f8359a129bb003891ee54c6fce0": "HIPPO",
    "0x763f63cbada3a932c46972c6c6dcf1abd8a9a73331908a1d7ef24c2232d85520": "NS",
}

Q = """query($after: String) {
  events(last: 50, before: $after, filter: {type: "%s"}) {
    pageInfo { hasPreviousPage startCursor }
    nodes { timestamp sender { address } contents { json } }
  }
}""" % SWAP


def gql(after):
    body = json.dumps({"query": Q, "variables": {"after": after}}).encode()
    req = urllib.request.Request(URL, data=body, headers={"Content-Type": "application/json"})
    for i in range(4):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return json.loads(r.read())
        except Exception as e:
            if i == 3:
                raise
            time.sleep(1.5 * (i + 1))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--hours", type=float, default=3.0)
    ap.add_argument("--max-pages", type=int, default=2000)
    args = ap.parse_args()

    cursor_path = os.path.join(RAW, "cursor.json")
    out_path = os.path.join(RAW, "swaps.jsonl")
    after = None
    hits, pages, oldest = 0, 0, None
    if os.path.exists(cursor_path):
        st = json.load(open(cursor_path))
        if st.get("done"):
            print("already done, delete cursor.json to refetch"); return
        after = st.get("cursor")

    t0 = time.time()
    with open(out_path, "a") as fh:
        while pages < args.max_pages:
            r = gql(after)
            if "errors" in r:
                print("ERR", json.dumps(r["errors"], ensure_ascii=False)[:200]); break
            con = r["data"]["events"]
            ns = con["nodes"]
            if not ns:
                break
            for n in ns:
                j = n["contents"]["json"]
                if j.get("pool") in TARGETS:
                    fh.write(json.dumps({
                        "pool": j["pool"],
                        "sym": TARGETS[j["pool"]],
                        "ts": n["timestamp"],
                        "sender": n["sender"]["address"],
                        "j": j,
                    }, ensure_ascii=False) + "\n")
                    hits += 1
            pages += 1
            oldest = ns[0]["timestamp"]
            after = con["pageInfo"]["startCursor"]
            if pages % 20 == 0:
                fh.flush()
                json.dump({"cursor": after, "done": False, "pages": pages,
                           "oldest": oldest, "hits": hits}, open(cursor_path, "w"))
                span = (time.time() - t0) / 60
                print(f"  {pages} pages / {pages*50} events / {hits} hits / "
                      f"oldest={oldest} / {span:.1f}min", flush=True)
            # 到了时间窗口就停
            over = (time.time() if not oldest else 0)
            from datetime import datetime, timezone
            ts = datetime.fromisoformat(ns[0]["timestamp"].replace("Z", "+00:00"))
            if (datetime.now(timezone.utc) - ts).total_seconds() > args.hours * 3600:
                break
            if not con["pageInfo"]["hasPreviousPage"]:
                break
        fh.flush()

    json.dump({"cursor": after, "done": True, "pages": pages,
               "oldest": oldest, "hits": hits}, open(cursor_path, "w"))
    print(f"DONE pages={pages} hits={hits} oldest={oldest}")


if __name__ == "__main__":
    main()
