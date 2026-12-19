"""探测：MoveCall 的 package address 字段到底能不能取到。

App 要做「按链上估值 gas」，需要知道一笔交易调用的是哪个包，
才能判断它是不是 Cetus 的 swap。

顺带统计：不同类型交易的 net gas 分布，用于给 gas 预算做参考。
"""
import json
import sys
import urllib.request

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"

Q = """
query PkgProbe($before: String) {
  checkpoints(last: 10, before: $before) {
    pageInfo { hasNextPage endCursor }
    nodes {
      sequenceNumber
      transactions(first: 20) {
        nodes {
          digest
          kind {
            __typename
            ... on ProgrammableTransaction {
              commands(first: 6) {
                nodes {
                  __typename
                  ... on MoveCallCommand {
                    function {
                      name
                      module { name package { address } }
                    }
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
    samples = []
    raw_module_dump = []
    for _ in range(20):
        d = q(Q, {"before": cursor} if cursor else {})
        if d.get("errors"):
            print("ERR:", json.dumps(d["errors"], ensure_ascii=False)[:300])
            break
        cp = (d.get("data") or {}).get("checkpoints") or {}
        for node in cp.get("nodes") or []:
            txs = ((node.get("transactions") or {}).get("nodes")) or []
            for t in txs:
                gs = ((((t.get("effects") or {}).get("gasEffects")) or {}).get("gasSummary")) or {}
                comp = int(gs.get("computationCost") or 0)
                stor = int(gs.get("storageCost") or 0)
                reb = int(gs.get("storageRebate") or 0)
                cmds = ((((t.get("kind") or {}).get("commands")) or {}).get("nodes")) or []
                names = []
                for c in cmds:
                    fn = c.get("function") or {}
                    if not fn:
                        continue
                    mod = fn.get("module") or {}
                    pkg = mod.get("package") or {}
                    names.append(
                        {
                            "fn": fn.get("name"),
                            "module": mod.get("name"),
                            "pkg_addr": pkg.get("address") if isinstance(pkg, dict) else None,
                            "pkg_raw": pkg if not isinstance(pkg, dict) else None,
                        }
                    )
                if names and len(raw_module_dump) < 6:
                    raw_module_dump.append(names[0])
                samples.append(
                    {
                        "net": comp + stor - reb,
                        "comp": comp,
                        "stor": stor,
                        "reb": reb,
                        "calls": names,
                    }
                )
        pi = cp.get("pageInfo") or {}
        if not pi.get("hasNextPage"):
            break
        cursor = pi.get("endCursor")

    print("=== package 字段样本 ===")
    for r in raw_module_dump:
        print(" ", json.dumps(r, ensure_ascii=False)[:220])

    cetus = []
    for s in samples:
        for c in s["calls"]:
            blob = json.dumps(c, ensure_ascii=False).lower()
            if "cetus" in blob:
                cetus.append(s)
                break

    print(f"\n样本交易 = {len(samples)}")
    if samples:
        nets = sorted(s["net"] for s in samples)
        print(
            f"net gas: 最小={nets[0]} p50={nets[len(nets)//2]} "
            f"p90={nets[int(len(nets)*0.9)]} 最大={nets[-1]}"
        )
    print(f"Cetus 命中 = {len(cetus)}")
    for s in cetus[:10]:
        print(
            f"  net={s['net']:>12} comp={s['comp']:>11} stor={s['stor']:>10} "
            f"reb={s['reb']:>10}  {[c['fn'] for c in s['calls']][:3]}"
        )
    if cetus:
        nets = sorted(s["net"] for s in cetus)
        print(f"Cetus net gas: 最小={nets[0]} p50={nets[len(nets)//2]} 最大={nets[-1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
