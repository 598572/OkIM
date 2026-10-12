#!/usr/bin/env python3
# ============================================
# 第十章 · 构建阶段依赖漏洞扫描（三分法第三环）
# ============================================
# 背景（2026-09-28 审计实录）：trivy fs 直接扫 jar 在 0.70/0.74 实测均不识别
# （单文件/目录/fat/散置/在线/离线 全形态 num=0），jar 分析器在近期版本失效。
# 但 trivy 的两件底层资产仍然可用：
#   ① trivy-java-db（SQLite）：jar sha1 → Maven 坐标（group:artifact:version）
#   ② trivy sbom 离线匹配引擎：读 CycloneDX，对主漏洞库（bbolt）查 CVE
# 本脚本把两半重新组装：提取 fat-jar 内嵌依赖 → 解析坐标 → 生成 CycloneDX SBOM，
# 交由调用方执行 `trivy sbom --offline-scan` 完成 CVE 匹配。
#
# 用法: jar-sbom-scan.py <fat-jar> <out.cdx.json> <summary.tsv追加模式>
#   环境变量 JAVA_DB（默认 ~/.cache/trivy/java-db/trivy-java.db）
# 退出码: 0=SBOM 生成成功（解析率 >= RESOLVE_MIN）；1=失败（fail-closed）
# ============================================
import base64
import hashlib
import json
import os
import sqlite3
import sys
import zipfile

RESOLVE_MIN = 0.90  # 坐标解析率下限：低于此值判定为索引库不匹配，拒绝静默降级


def resolve_gav(cur, name_ver, sha1_hex):
    """优先 sha1 精确命中；退化按文件名 name-version 贪婪拆分匹配。"""
    row = cur.execute(
        "SELECT a.group_id,a.artifact_id,i.version FROM indices i "
        "JOIN artifacts a ON a.id=i.artifact_id WHERE i.sha1=?",
        (sha1_hex,),
    ).fetchone()
    if row:
        return row
    sep = name_ver.rfind("-")
    while sep > 0:
        aid, ver = name_ver[:sep], name_ver[sep + 1:]
        rows = cur.execute(
            "SELECT a.group_id FROM indices i JOIN artifacts a ON a.id=i.artifact_id "
            "WHERE a.artifact_id=? AND i.version=? LIMIT 1",
            (aid, ver),
        ).fetchall()
        if rows:
            return (rows[0][0], aid, ver)
        sep = name_ver.rfind("-", 0, sep)
    return None


def main(jar_path, out_path, summary_path):
    java_db = os.environ.get(
        "JAVA_DB",
        os.path.join(
            os.path.expanduser("~"), ".cache", "trivy", "java-db", "trivy-java.db"
        ),
    )
    if not os.path.isfile(java_db):
        print(f"FATAL: java-db 不存在: {java_db}（离线索引库未播种）")
        return 1
    if not os.path.isfile(jar_path):
        print(f"FATAL: 制品不存在: {jar_path}")
        return 1

    conn = sqlite3.connect(java_db)
    cur = conn.cursor()

    components = []
    total = 0
    with zipfile.ZipFile(jar_path) as z:
        for name in z.namelist():
            if not (name.startswith("BOOT-INF/lib/") and name.endswith(".jar")):
                continue
            total += 1
            data = z.read(name)
            sha1_b64 = base64.b64encode(hashlib.sha1(data).digest()).decode()
            name_ver = os.path.basename(name)[:-4]
            row = resolve_gav(cur, name_ver, sha1_b64)
            if row:
                g, a, v = row
                components.append(
                    {
                        "type": "library",
                        "name": f"{g}:{a}",
                        "version": v,
                        "purl": f"pkg:maven/{g}/{a}@{v}",
                    }
                )
    conn.close()

    if total == 0:
        print(f"FATAL: {jar_path} 不是含 BOOT-INF/lib 的 fat-jar，拒绝空扫")
        return 1
    rate = len(components) / total
    if rate < RESOLVE_MIN:
        print(
            f"FATAL: {jar_path} 坐标解析率 {rate:.0%}（{len(components)}/{total}）"
            f"低于 {RESOLVE_MIN:.0%}，java-db 与制品可能不匹配，拒绝假绿"
        )
        return 1

    bom = {
        "bomFormat": "CycloneDX",
        "specVersion": "1.4",
        "version": 1,
        "metadata": {
            "component": {
                "type": "application",
                "name": os.path.basename(jar_path),
            }
        },
        "components": components,
    }
    with open(out_path, "w") as f:
        json.dump(bom, f)
    with open(summary_path, "a") as f:
        f.write(
            f"{os.path.basename(jar_path)[:-4]}\t{total}\t{len(components)}\t{rate:.0%}\n"
        )
    print(
        f"OK: {os.path.basename(jar_path)} 内嵌依赖 {total}，解析 {len(components)}（{rate:.0%}）"
    )
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 4:
        print("用法: jar-sbom-scan.py <fat-jar> <out.cdx.json> <summary.tsv>")
        sys.exit(1)
    sys.exit(main(sys.argv[1], sys.argv[2], sys.argv[3]))
