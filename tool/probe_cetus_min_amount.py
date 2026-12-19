"""实测：极小额 SUI 在 Cetus 上能不能拿到报价、能不能成交。

用户余额 0.001986682 SUI，之前 App 硬编码预留 3 SUI gas 导致完全无法兑换。
这里用链上真实池子数据验证：
1. 这个数量级 Cetus 有没有池子；
2. 最小可成交数量大概是多少；
3. 实际 gas 花多少（决定 gas 预留该定多少）。
"""
import json
import sys
import urllib.request

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"

Q = """
query CetusPools {
  transactionBlocks(
    first: 20,
    filter: {
      function: "0x1eabed72c53feb3805c3c68b4e663b1bd3e2ed34b131b4241a1ec1b2f634b::entry::swap_a2b"
    }
  ) {
    nodes {
      timestamp
      effects {
        balanceChanges(first: 10) {
          nodes { amount coinType { repr } owner { address } }
        }
        gasEffects { gasSummary { computationCost storageCost storageRebate } }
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
    d = q(Q)
    if d.get("errors"):
        print("ERR:", json.dumps(d["errors"], ensure_ascii=False)[:500])
        return 1
    nodes = (
        (d.get("data") or {}).get("transactionBlocks", {}).get("nodes") or []
    )
    print(f"找到 Cetus swap_a2b 交易 {len(nodes)} 笔\n")

    gas_nets = []
    swap_amounts = []
    for n in nodes:
        eff = n.get("effects") or {}
        gs = ((eff.get("gasEffects") or {}).get("gasSummary")) or {}
        comp = int(gs.get("computationCost") or 0)
        stor = int(gs.get("storageCost") or 0)
        reb = int(gs.get("storageRebate") or 0)
        net = comp + stor - reb
        gas_nets.append((net, comp, stor, reb))

        for bc in ((eff.get("balanceChanges") or {}).get("nodes") or []):
            ct = (bc.get("coinType") or {}).get("repr") or ""
            if "::sui::SUI" in ct:
                amt = int(bc.get("amount") or 0)
                if amt != 0:
                    swap_amounts.append(amt)

    if gas_nets:
        nets = sorted(x[0] for x in gas_nets)
        print("Cetus swap 的 net gas (MIST):")
        print(f"  最小={nets[0]} p50={nets[len(nets)//2]} 最大={nets[-1]}")
        print(f"  → 约 {nets[len(nets)//2]/1e6:.4f} SUI (p50)")
        for g in gas_nets[:5]:
            print(f"    net={g[0]:>10} comp={g[1]:>10} stor={g[2]:>10} reb={g[3]:>10}")

    if swap_amounts:
        amts = sorted(abs(a) for a in swap_amounts)
        print("\n链上 swap 的 SUI 金额 (MIST):")
        print(f"  最小={amts[0]} ({amts[0]/1e9:.9f} SUI)")
        print(f"  p50={amts[len(amts)//2]} ({amts[len(amts)//2]/1e9:.9f} SUI)")
        print(f"  最大={amts[-1]} ({amts[-1]/1e9:.9f} SUI)")
        print("\n→ 最小可观测成交额是链上真实存在的量级")
        print(f"  用户余额 1986682 MIST = 0.001986682 SUI")
        print(f"  是否在观测区间内: {amts[0] <= 1986682 <= amts[-1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
