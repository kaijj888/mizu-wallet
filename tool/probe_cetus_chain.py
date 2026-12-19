"""扫链上最近区块，找 Cetus 包的真实调用，统计 gas 与成交金额。

用途：
1. 给 App 的 gas 预算做「按链上估值」的依据；
2. 验证极小额（如 0.001986682 SUI）在链上是否真的能成交。

用法：python3 tool/probe_cetus_chain.py
"""
import json
import sys
import urllib.request

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"
CETUS_PKG = "0x1eabed72c53feb3805120a081dc15963c204dc8d091542592abaf7a35689b2fb"

Q = """
query Scan($before: String) {
  checkpoints(last: 6, before: $before) {
    pageInfo { hasNextPage endCursor }
    nodes {
      transactions(first: 20) {
        nodes {
          kind {
            ... on ProgrammableTransaction {
              commands(first: 4) {
                nodes {
                  ... on MoveCallCommand {
                    function { name module { name package { address } } }
                  }
                }
              }
            }
          }
          effects {
            balanceChanges(first: 10) { nodes { amount coinType { repr } } }
            gasEffects { gasSummary { computationCost storageCost storageRebate } }
          }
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
    with urllib.request.urlopen(req, timeout=40) as r:
        return json.loads(r.read())


def main():
    cursor = None
    cetus = []
    allnet = []
    for _ in range(25):
        d = q(Q, {"before": cursor} if cursor else {})
        if d.get("errors"):
            print("ERR:", json.dumps(d["errors"], ensure_ascii=False)[:300])
            break
        cp = d["data"]["checkpoints"]
        for node in cp["nodes"]:
            txs = (node.get("transactions") or {}).get("nodes") or []
            for t in txs:
                eff = t.get("effects") or {}
                gs = ((eff.get("gasEffects") or {}).get("gasSummary")) or {}
                comp = int(gs.get("computationCost") or 0)
                stor = int(gs.get("storageCost") or 0)
                reb = int(gs.get("storageRebate") or 0)
                net = comp + stor - reb
                allnet.append(net)
                cmds = (((t.get("kind") or {}).get("commands")) or {}).get("nodes") or []
                for c in cmds:
                    fn = c.get("function") or {}
                    mod = fn.get("module") or {}
                    pkg = ((mod.get("package") or {}).get("address") or "")
                    if pkg.lower() == CETUS_PKG.lower():
                        cetus.append((net, comp, stor, reb, mod.get("name"), fn.get("name"), t))
                        break
        pi = cp["pageInfo"]
        if not pi["hasNextPage"]:
            break
        cursor = pi["endCursor"]

    print(f"扫描交易 {len(allnet)} 笔，命中 Cetus 包 {len(cetus)} 笔")
    if allnet:
        n = sorted(x for x in allnet if x > 0)
        if n:
            print(f"全部交易 net gas: p50={n[len(n)//2]} p90={n[int(len(n)*0.9)]} max={n[-1]}")
    if not cetus:
        return 0

    n = sorted(x[0] for x in cetus)
    print(f"\nCetus net gas: 最小={n[0]} p50={n[len(n)//2]} 最大={n[-1]} (p50≈{n[len(n)//2]/1e6:.4f} SUI)")
    amts = []
    for g in cetus[:10]:
        print(f"   net={g[0]:>10} comp={g[1]:>10} stor={g[2]:>10} reb={g[3]:>10}  {g[4]}::{g[5]}")
        changes = ((g[6].get("effects") or {}).get("balanceChanges") or {}).get("nodes") or []
        for bc in changes:
            ct = (bc.get("coinType") or {}).get("repr") or ""
            if "::sui::SUI" in ct:
                a = int(bc.get("amount") or 0)
                if a:
                    amts.append(abs(a))
    if amts:
        a = sorted(amts)
        print(f"\nSUI 金额(MIST): 最小={a[0]} ({a[0]/1e9:.9f} SUI) 最大={a[-1]} ({a[-1]/1e9:.4f} SUI)")
        print(f"用户余额 1986682 MIST (0.001986682 SUI) 在区间内: {a[0] <= 1986682 <= a[-1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
