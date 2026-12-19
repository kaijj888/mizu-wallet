#!/usr/bin/env python3
"""把 lib/core/sui_api.dart 里所有 GraphQL 查询抽出来，逐条打到真实节点验证。

背景：交易详情页曾报
    Field "amounts" of type "TransactionArgument" must have a selection of subfields
原因是查询里用了 schema 中不存在的联合成员类型（`Result` 而不是 `TxResult`），
以及标量字段误加 selection。这类错误**只在运行时**暴露，
编译期和静态分析都发现不了。

用法：
    python3 tool/verify_graphql.py                 # 全部查询
    python3 tool/verify_graphql.py TransactionDetail # 只验某一条
"""

import json
import re
import sys
import urllib.error
import urllib.request
from pathlib import Path

ENDPOINT = "https://graphql.mainnet.sui.io/graphql"
ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "lib" / "core" / "sui_api.dart"

# 每条查询要用的变量
VARS = {
    "Validators": {"cursor": None},
    "NetworkOverview": {},
    "ExplorerOverview": {},
    "ActiveSample": {"before": None},
    "CheckpointAt": {"seq": 341174545},
    "Checkpoints": {"count": 3, "before": None},
    "Transactions": {"count": 3, "before": None, "filter": None},
    "WalletOverview": {"address": "0x243b98baea1a3000000000000000000000000000000000000000000000000000"},
    "Coins": {"address": "0x243b98baea1a3000000000000000000000000000000000000000000000000000",
              "t": "0x2::sui::SUI"},
    "Published": {"address": "0x243b98baea1a3000000000000000000000000000000000000000000000000000"},
    "MovePackage": {"id": "0x5"},
    "CoinMeta": {"type": "0x2::sui::SUI"},
    "TransactionDetail": {"digest": "CRfxbSNR9tonTHY6VRaij7RRMfT9Z9BBUKhJ6pw8uCJb"},
    "ObjectDetail": {"id": "0x5"},
    "ObjectVersion": {"address": "0x5"},
    "CheckpointDetail": {"sequence": 341174545},
    "CheckpointDetailFull": {"sequence": 341174545},
    "CheckpointValidators": {"sequence": 341174545, "cursor": None},
    "CheckpointValidatorTotals": {"sequence": 341174545},
    "CheckpointMetrics": {},
    "ChainMetrics": {},
}


def extract_queries() -> dict:
    """从 Dart 源码里抽出所有 GraphQL 查询字符串。

    形如：
        const operation = r'''
          query Foo($x: Int!) { ... }
        ''';
    """
    text = SRC.read_text()
    pattern = re.compile(
        r"(?:const|final)\s+operation\s*=\s*r?'''\s*\n(.*?)'''",
        re.S,
    )
    out = {}
    for m in pattern.finditer(text):
        body = m.group(1)
        name_m = re.search(r"query\s+(\w+)", body)
        if not name_m:
            continue
        out[name_m.group(1)] = body
    return out


def strip_dart_escapes(s: str) -> str:
    """Dart raw string r'''...''' 里的 \$ 仍是转义（\$ 表示字面 $）。"""
    return s.replace("\\$", "$")


def run(query: str, variables: dict) -> dict:
    payload = {"query": query, "variables": {k: v for k, v in variables.items() if v is not None}}
    req = urllib.request.Request(
        ENDPOINT,
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=45) as r:
            return json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        body = e.read().decode()
        try:
            return json.loads(body)
        except Exception:
            return {"HTTP_ERROR": body[:600]}
    except Exception as e:  # 网络抖动
        return {"NET_ERROR": str(e)}


def main() -> None:
    only = sys.argv[1] if len(sys.argv) > 1 else None
    queries = extract_queries()
    if not queries:
        sys.exit("!! 没从源码里抽到任何查询")

    if only:
        if only not in queries:
            sys.exit(f"!! 没找到查询 {only}；现有：{', '.join(sorted(queries))}")
        queries = {only: queries[only]}

    print(f"共 {len(queries)} 条查询待验证 → {ENDPOINT}\n")
    failed = []
    for name, body in sorted(queries.items()):
        q = strip_dart_escapes(body)
        variables = VARS.get(name, {})
        res = run(q, variables)

        if "HTTP_ERROR" in res:
            status = "FAIL(HTTP)"
            detail = res["HTTP_ERROR"][:300]
        elif "NET_ERROR" in res:
            status = "SKIP(NET)"
            detail = res["NET_ERROR"][:120]
        elif res.get("errors"):
            status = "FAIL(GQL)"
            detail = "; ".join(e.get("message", "") for e in res["errors"])[:300]
        else:
            status = "PASS"
            detail = ""

        print(f"  [{status:9}] {name}")
        if detail:
            print(f"              {detail}")
            failed.append(name)

    print()
    if failed:
        print(f"❌ {len(failed)} 条查询失败: {', '.join(failed)}")
        sys.exit(1)
    print(f"✅ 全部 {len(queries)} 条查询通过")


if __name__ == "__main__":
    main()
