"""把抓到的原始 SwapEvent 压缩成 App 可用的市场快照 JSON。

价格来源：Cetus 的 `SwapEvent` 自带 `after_sqrt_price`（Q64.64 定点数），
换算公式 `price = (sqrt / 2^64)^2`，再按两边精度差调整量纲。这不是估算，
每一根蜡烛都能追到具体的交易哈希对应的事件。

用法：
    python3 tool/onchain/build_market_json.py
输出：
    assets/onchain/markets.json
"""
import json, os, math
from collections import defaultdict
from datetime import datetime, timezone

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RAW = os.path.join(HERE, "raw", "swaps.jsonl")
POOL_META = os.path.join(HERE, "raw", "pool_meta.json")
OUT = os.path.join(ROOT, "assets", "onchain", "markets.json")

Q64 = 2 ** 64

# 选中的池子都是 A=meme / B=SUI（由 fetch_pool_meta.py 从链上对象读出类型，
# 已知顺序），所以价格、成交量都按「A 侧是币、B 侧是 SUI」换算。


def price_of(sqrt_str, dec_a, dec_b):
    sqrt = int(sqrt_str)
    if sqrt <= 0:
        return None
    raw = (sqrt / Q64) ** 2          # raw_b per raw_a
    return raw * (10 ** (dec_a - dec_b))


def bucket(ts: datetime, secs: int) -> int:
    return int(ts.timestamp()) // secs * secs


def main():
    meta = {}
    if os.path.exists(POOL_META):
        d = json.load(open(POOL_META))
        meta = d.get("meta", {})
        rows = {r["pool"]: r for r in d.get("rows", [])}
    else:
        rows = {}

    by_pool = defaultdict(list)
    # 断点续传 + 多次追加重跑时，同一条 SwapEvent 会被写进 jsonl 两遍。
    # 不去重的话成交量翻倍、成交笔数虚高、K 线里出现「同一秒两根」。
    # 键取 (池子, 时间戳, 进额, 出额, 发送方)：同一毫秒、同池子、同额度、
    # 同发送方的两笔不同交易实际上不会同时存在，这个键足够稳。
    seen = set()
    for line in open(RAW):
        line = line.strip()
        if not line:
            continue
        e = json.loads(line)
        j = e["j"]
        key = (e["pool"], e["ts"], j.get("amount_in"), j.get("amount_out"),
               e["sender"])
        if key in seen:
            continue
        seen.add(key)
        by_pool[e["pool"]].append(e)

    markets = []
    for pool, evs in by_pool.items():
        row = rows.get(pool)
        if not row:
            continue
        sym = evs[0]["sym"]
        a_type, b_type = row["a"], row["b"]
        ma, mb = meta.get(a_type) or {}, meta.get(b_type) or {}
        dec_a = ma.get("decimals") or 9
        dec_b = mb.get("decimals") or 9

        evs.sort(key=lambda e: e["ts"])
        points = []
        for e in evs:
            j = e["j"]
            p = price_of(j["after_sqrt_price"], dec_a, dec_b)
            if p is None or not math.isfinite(p) or p <= 0:
                continue
            ts = datetime.fromisoformat(e["ts"].replace("Z", "+00:00"))
            atob = bool(j.get("atob"))
            # A=meme, B=SUI：atob=true 表示用户给 meme 拿走 SUI → 卖出
            side = "sell" if atob else "buy"
            sui = int(j["amount_out"] if atob else j["amount_in"]) / (10 ** dec_b)
            tok = int(j["amount_in"] if atob else j["amount_out"]) / (10 ** dec_a)
            points.append({
                "ts": ts, "price": p, "side": side,
                "sui": sui, "tokens": tok,
                "sender": e["sender"],
            })

        if not points:
            continue

        # 按 1m/5m/15m/1h 聚合成 OHLCV
        candles = {}
        for name, secs in (("1m", 60), ("5m", 300), ("15m", 900), ("1h", 3600)):
            buckets = {}
            for p in points:
                k = bucket(p["ts"], secs)
                b = buckets.get(k)
                if b is None:
                    buckets[k] = [p["price"], p["price"], p["price"], p["price"], p["sui"]]
                else:
                    b[1] = max(b[1], p["price"])
                    b[2] = min(b[2], p["price"])
                    b[3] = p["price"]
                    b[4] += p["sui"]
            # 补空档：没有成交的分钟不能直接跳过，否则时间轴被压缩，
            # 两笔相隔 20 分钟的成交会画成相邻的两根蜡烛。用「前收盘价」
            # 补一根平线（量 0），这是行情软件的标准做法。
            grid, prev_close = [], None
            for k in range(min(buckets), max(buckets) + 1, secs):
                b = buckets.get(k)
                if b is None:
                    if prev_close is None:
                        continue
                    grid.append([k, prev_close, prev_close, prev_close, prev_close, 0.0])
                else:
                    grid.append([k, b[0], b[1], b[2], b[3], b[4]])
                    prev_close = b[3]
            candles[name] = grid

        first, last = points[0]["price"], points[-1]["price"]
        total_sui = sum(p["sui"] for p in points)
        addrs = {p["sender"] for p in points}
        reserve_a = row["ra"] / (10 ** dec_a)
        reserve_b = row["rb"] / (10 ** dec_b)
        supply = float(ma.get("supply") or 0) / (10 ** dec_a)

        trades = [
            {"ts": p["ts"].isoformat().replace("+00:00", "Z"),
             "side": p["side"], "sui": round(p["sui"], 6),
             "tokens": round(p["tokens"], 6), "price": p["price"],
             "trader": p["sender"]}
            for p in points[-60:]][::-1]

        markets.append({
            "poolId": pool,
            "coinType": a_type,
            "symbol": sym,
            "name": sym,
            "decimals": dec_a,
            "suiDecimals": dec_b,
            "supply": str(ma.get("supply") or ""),
            "feeRate": row["fee"],
            "reserveSui": reserve_b,
            "priceSui": last,
            "priceChange": (last / first - 1) if first else 0.0,
            "volumeSui": total_sui,
            "tradeCount": len(points),
            "activeAddresses": len(addrs),
            "marketCapSui": last * supply if supply else 0.0,
            "windowStart": points[0]["ts"].isoformat().replace("+00:00", "Z"),
            "windowEnd": points[-1]["ts"].isoformat().replace("+00:00", "Z"),
            "candles": candles,
            "trades": trades,
        })

    markets.sort(key=lambda m: -m["volumeSui"])
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    payload = {
        "source": "sui-mainnet-graphql",
        "note": "真实链上成交，由 Cetus SwapEvent 的 after_sqrt_price 还原价格",
        "fetchedAt": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
        "markets": markets,
    }
    json.dump(payload, open(OUT, "w"), ensure_ascii=False, indent=1)
    print(f"{OUT}  {len(markets)} markets  {os.path.getsize(OUT)/1024:.1f} KB")
    for m in markets:
        cs = {k: len(v) for k, v in m["candles"].items()}
        print(f"  {m['symbol']:10} price={m['priceSui']:.6g} vol={m['volumeSui']:.1f} SUI "
              f"trades={m['tradeCount']} addr={m['activeAddresses']} candles={cs} "
              f"window={m['windowStart']}~{m['windowEnd']}")


if __name__ == "__main__":
    main()
