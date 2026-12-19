"""探测链上真实 gas 分布，用于给 App 的 gas 预算做「按链上估值」。

数据来源：GraphQL 扫最近若干区块的 transactions，收集
  - 全部交易的 net gas（computationCost + storageCost - storageRebate）
  - Cetus 交易的 net gas（swap 场景）

用法：python3 tool/probe_gas_stats.py
"""
import json
import sys
import urllib.request

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"

Q = """
query GasProbe($before: String) {
  checkpoints(last: 10, before: $before) {
    pageInfo { hasNextPage endCursor }
    nodes {
      sequenceNumber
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
          effects { gasEffects { gasSummary { computationCost storageCost storageRebate } } }
        }
      }
    }
  }
}
"""


def q(query, variables=None):
    body = json.dumps({"query": query, "variables": variables or {}}).encode()
    req = urllib.request.Request(
        ENDPOINT,
        data=body,
        headers={"Content-Type": "application/json", "User-Agent": "mizu-probe"},
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


def main():
    cursor = None
    cetus = []
    everything = []
    for _ in range(20):
        d = q(Q, {"before": cursor} if cursor else {})
        if d.get("errors"):
            print("ERR:", json.dumps(d["errors"], ensure_ascii=False)[:400])
            break
        cp = (d.get("data") or {}).get("checkpoints") or {}
        for node in cp.get("nodes") or []:
            txs = ((node.get("transactions") or {}).get("nodes")) or []
            for t in txs:
                gs = ((((t.get("effects") or {}).get("gasEffects")) or {}).get("gasSummary")) or {}
                comp = int(gs.get("computationCost") or 0)
                stor = int(gs.get("storageCost") or 0)
                reb = int(gs.get("storageRebate") or 0)
                net = comp + stor - reb
                everything.append(net)
                cmds = ((((t.get("kind") or {}).get("commands")) or {}).get("nodes")) or []
                for c in cmds:
                    fn = c.get("function") or {}
                    mod = fn.get("module") or {}
                    pkg = ((mod.get("package") or {}).get("address") or "")
                    modname = mod.get("name", "")
                    if "cetus" in pkg.lower() or "cetus" in modname.lower():
                        cetus.append((net, comp, stor, reb, modname, fn.get("name")))
        pi = cp.get("pageInfo") or {}
        if not pi.get("hasNextPage"):
            break
        cursor = pi.get("endCursor")

    print(f"扫描交易总数 = {len(everything)}")
    if everything:
        s = sorted(everything)
        print(
            f"全部交易 net gas: 最小={s[0]} p50={s[len(s)//2]} "
            f"p90={s[int(len(s)*0.9)]} 最大={s[-1]}"
        )
    print(f"\nCetus 交易样本 = {len(cetus)}")
    for g in cetus[:15]:
        print(f"  net={g[0]:>12} comp={g[1]:>11} stor={g[2]:>10} reb={g[3]:>10}  {g[4]}::{g[5]}")
    if cetus:
        nets = sorted(x[0] for x in cetus)
        p90i = min(len(nets) - 1, int(len(nets) * 0.9))
        print(f"\nCetus net gas: 最小={nets[0]} p50={nets[len(nets)//2]} p90={nets[p90i]} 最大={nets[-1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
