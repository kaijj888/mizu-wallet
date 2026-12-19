"""验证 App 的 gas 估算逻辑（lib/core/gas_estimate.dart）在真实链上跑得通。

与 Dart 侧保持同一套算法：
1. 扫最近区块的 transactions；
2. 收集 net gas = computationCost + storageCost - storageRebate（负数丢弃）；
3. 按交易特征（第一个 MoveCall 的模块名）分组；
4. 取 p90 × 1.3 安全系数作为 gas 预算。

跑法：python3 tool/verify_gas_estimate.py
"""
import json
import sys
import urllib.request

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"

OPERATION = """
query GasSamples($before: String) {
  checkpoints(last: 8, before: $before) {
    pageInfo { hasNextPage endCursor }
    nodes {
      transactions(first: 20) {
        nodes {
          kind {
            __typename
            ... on ProgrammableTransaction {
              commands(first: 6) {
                nodes {
                  __typename
                  ... on MoveCallCommand {
                    function { name module { name package { address } } }
                  }
                }
              }
            }
          }
          effects {
            gasEffects { gasSummary { computationCost storageCost storageRebate } }
          }
        }
      }
    }
  }
}
"""

SAFETY_FACTOR = 1.3
FLOOR_MIST = 100000


def q(query, variables=None):
    body = json.dumps({"query": query, "variables": variables or {}}).encode()
    req = urllib.request.Request(
        ENDPOINT,
        data=body,
        headers={"Content-Type": "application/json", "User-Agent": "mizu-verify"},
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


def signature_of(commands):
    """与 Dart 侧 _signatureOf 完全一致。"""
    for command in commands:
        if command.get("__typename") != "MoveCallCommand":
            continue
        function = command.get("function")
        if not function:
            continue
        module = function.get("module") or {}
        module_name = (module.get("name") or "").lower()
        function_name = (function.get("name") or "").lower()
        package = ((module.get("package") or {}).get("address") or "").lower()
        if module_name == "cetus" and function_name in ("swap_a2b", "swap_b2a"):
            return "cetus_swap"
        if "cetus" in package or module_name in {
            "clearing_house",
            "balance_manager",
            "deepbook",
            "interface",
        }:
            return f"cetus_{module_name or 'other'}"
        if "coin" in package:
            return "coin"
        if "publish" in module_name:
            return "publish"
        if "transfer" in module_name:
            return "transfer"
        return module_name or "generic"
    return "generic"


def percentile(values, p):
    if not values:
        return 0
    if len(values) == 1:
        return values[0]
    index = (len(values) - 1) * p
    lower = int(index)
    upper = min(lower + 1, len(values) - 1)
    weight = index - lower
    return round(values[lower] * (1 - weight) + values[upper] * weight)


def main():
    samples = []
    cursor = None
    for _ in range(4):
        d = q(OPERATION, {"before": cursor} if cursor else {})
        if d.get("errors"):
            print("ERR:", json.dumps(d["errors"], ensure_ascii=False)[:300])
            break
        cp = d["data"]["checkpoints"]
        for node in cp["nodes"]:
            txs = (node.get("transactions") or {}).get("nodes") or []
            for tx in txs:
                summary = (
                    (((tx.get("effects") or {}).get("gasEffects")) or {}).get("gasSummary") or {}
                )
                comp = int(summary.get("computationCost") or 0)
                stor = int(summary.get("storageCost") or 0)
                reb = int(summary.get("storageRebate") or 0)
                net = comp + stor - reb
                if net <= 0:
                    continue
                commands = (
                    (((tx.get("kind") or {}).get("commands")) or {}).get("nodes") or []
                )
                samples.append((signature_of(commands), net))
        pi = cp["pageInfo"]
        if not pi.get("hasNextPage"):
            break
        cursor = pi.get("endCursor")
        if cursor is None:
            break

    if not samples:
        print("没采到样本")
        return 1

    by_sig = {}
    for sig, net in samples:
        by_sig.setdefault(sig, []).append(net)

    print(f"样本总数 = {len(samples)}，分组数 = {len(by_sig)}\n")
    print(f"{'分组':<24} {'样本':>5} {'p90':>12} {'预算(p90*1.3)':>16}  ≈SUI")
    print("-" * 78)
    for sig, values in sorted(by_sig.items(), key=lambda kv: -len(kv[1]))[:15]:
        values = sorted(values)
        p90 = percentile(values, 0.90)
        budget = max(FLOOR_MIST, round(p90 * SAFETY_FACTOR))
        print(f"{sig:<24} {len(values):>5} {p90:>12} {budget:>16}  {budget/1e6:.4f}")

    allv = sorted(v for _, v in samples)
    p90 = percentile(allv, 0.90)
    budget = max(FLOOR_MIST, round(p90 * SAFETY_FACTOR))
    print("-" * 78)
    print(f"{'【全体兜底】':<22} {len(allv):>5} {p90:>12} {budget:>16}  {budget/1e6:.4f}")
    print(f"\n旧的硬编码值 = 3000000 MIST (3.0000 SUI)")
    print(f"新的链上估值 = {budget} MIST ({budget/1e6:.4f} SUI)")
    print(f"倍率 = {3000000/budget:.1f}x  —— 旧值高估了这么多")
    return 0


if __name__ == "__main__":
    sys.exit(main())
