#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""统一发版脚本（收敛历史 release_dispatch_v1xx.py 系列）。

用法（需要 GITHUB_TOKEN 环境变量，repo 权限：contents+actions）：
    python scripts/release.py 1.7.7            # tag v1.7.7 + Release + 构建 + 轮询 + 资产核对
    python scripts/release.py 1.7.7 --notes-file notes.txt

流程与守卫：
1. 校验 main HEAD 的 pubspec version == 目标版本（不一致直接拒绝）
2. 校验 CHANGELOG.md 含 "## v<版本>" 段落（不发"无说明"的版）
3. 建 tag（已存在则跳过）→ 建 Release（带说明）→ 触发 release 构建 → 轮询 → 资产与说明核对
"""
import argparse
import json
import os
import sys
import time
import urllib.request

BASE = 'https://api.github.com/repos/skandy03/tidy'
UA = 'tidy-release-script'


def die(msg):
    print(f'FATAL: {msg}', file=sys.stderr)
    sys.exit(1)


def api(method, path, payload=None, token=None, tries=8):
    data = json.dumps(payload).encode() if payload is not None else None
    headers = {
        'Authorization': f'Bearer {token}',
        'Accept': 'application/vnd.github+json',
        'User-Agent': UA,
    }
    last = None
    for a in range(tries):
        try:
            req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
            with urllib.request.urlopen(req, timeout=90) as r:
                body = r.read()
            return json.loads(body) if body else {}
        except urllib.error.HTTPError as e:
            # 限流/服务端瞬时错误重试；4xx 客户端错误直接返回（重试无意义）
            if e.code in (429, 500, 502, 503, 504) and a < tries - 1:
                last = e
                print(f'  retry {a + 1}: HTTP {e.code}', flush=True)
                time.sleep(5 * (a + 1))
                continue
            return {'_status': e.code, '_body': e.read().decode('utf-8', 'replace')}
        except Exception as e:
            last = e
            print(f'  retry {a + 1}: {e}', flush=True)
            time.sleep(5 * (a + 1))
    raise last


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('version', help='发布版本号，如 1.7.7（不带 v 与 build 号）')
    ap.add_argument('--notes-file', help='说明文本文件（默认从远端 CHANGELOG.md 提取段落）')
    ap.add_argument('--timeout-min', type=int, default=50, help='构建轮询上限（分钟）')
    args = ap.parse_args()

    token = os.environ.get('GITHUB_TOKEN') or die('缺少 GITHUB_TOKEN 环境变量')
    tag = f'v{args.version}'

    # 1. main HEAD 与 pubspec 版本一致性
    ref = api('GET', '/git/refs/heads/main', token=token)
    sha = ref['object']['sha']
    pubspec = api('GET', f'/contents/app/pubspec.yaml?ref={sha}', token=token)
    import base64
    text = base64.b64decode(pubspec['content']).decode('utf-8')
    version = next((l.split()[1].split('+')[0] for l in text.splitlines()
                    if l.startswith('version:')), None)
    print(f'remote main = {sha[:10]}, pubspec version = {version}')
    if version != args.version:
        die(f'pubspec 版本 {version} != 目标 {args.version}：先 bump 并推送版本号提交')
    if f'+{args.version}' not in text and f'version: {version}+' not in text:
        pass  # build 号存在与否不影响，只校验 major.minor.patch

    # 2. CHANGELOG 段落（硬门禁）
    if args.notes_file:
        notes = open(args.notes_file, encoding='utf-8').read()
    else:
        ch = api('GET', f'/contents/CHANGELOG.md?ref={sha}', token=token)
        ch_text = base64.b64decode(ch['content']).decode('utf-8')
        notes = _extract_section(ch_text, tag)
    if not notes.strip():
        die(f'CHANGELOG.md 缺少 {tag} 段落——先补更新说明（CI 硬门禁同样会拦）')

    # 3. tag + Release
    r = api('POST', '/git/refs', {'ref': f'refs/tags/{tag}', 'sha': sha}, token=token)
    if r.get('_status') == 422 or ('_status' in r and 'already exists' in r.get('_body', '')):
        print(f'tag {tag} 已存在，跳过')
    else:
        print(f'tag {tag} created')
    r = api('POST', '/releases', {
        'tag_name': tag,
        'name': f'简物 {tag}',
        'body': notes,
        'target_commitish': 'main',
    }, token=token)
    print('release created' if '_status' not in r else f'release: {r["_status"]} {r.get("_body", "")[:200]}')

    # 4. dispatch release 构建
    known = {x['id'] for x in api('GET', '/actions/workflows/build-apk.yml/runs?per_page=10',
                                  token=token)['workflow_runs']}
    api('POST', '/actions/workflows/build-apk.yml/dispatches', {
        'ref': 'main',
        'inputs': {'build_mode': 'release', 'release_tag': tag},
    }, token=token)
    print('dispatched release build, polling ...')

    # 5. 轮询：只认本次 dispatch 产生的 run（event + head_sha + 创建时间三重过滤）
    dispatched_at = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())
    final = None
    run_id = None
    for i in range(args.timeout_min * 2):
        time.sleep(30)
        try:
            runs = api('GET', '/actions/workflows/build-apk.yml/runs?per_page=10',
                       token=token)['workflow_runs']
        except Exception as e:
            print(f'  poll retry: {e}')
            continue
        mine = [x for x in runs
                if x['event'] == 'workflow_dispatch'
                and x['head_sha'] == sha
                and x['created_at'] >= dispatched_at
                and x['id'] not in known]
        if not mine:
            continue
        run = mine[0]
        run_id = run['id']
        print(f"  run {run['id']} status={run['status']} conclusion={run['conclusion']}")
        if run['status'] == 'completed':
            final = run['conclusion']
            break

    # 6. 资产与说明核对（假绿守卫：任何一项不达标都以非零退出）
    r = api('GET', f'/releases/tags/{tag}', token=token)
    assets = r.get('assets', []) if isinstance(r, dict) else []
    print('assets: ' + (', '.join(f"{a['name']}({a['size'] // 1048576}MB)" for a in assets) or 'none'))
    body = (r.get('body') or '').lstrip()
    body_ok = body.startswith(notes.lstrip()[:20])
    print(f'body intact: {body_ok}')

    problems = []
    if final != 'success':
        problems.append(f'构建结论={final or "超时"}')
    if not assets:
        problems.append('Release 无资产')
    apk = [a for a in assets if a['name'].endswith('.apk')]
    if apk and apk[0]['size'] < 10 * 1024 * 1024:
        problems.append(f'APK 体积异常({apk[0]["size"] // 1048576}MB < 10MB)')
    if not body_ok:
        problems.append('Release 说明与 CHANGELOG 不一致')
    if problems:
        for p in problems:
            print(f'CHECK_FAIL: {p}', file=sys.stderr)
        sys.exit(1)

    # 7. 台账自动回写（本地 docs/RELEASE_STATE.md 插入一行，提交推送由操作者完成）
    _update_ledger(args.version, sha, run_id, apk[0] if apk else None, assets)
    print('RELEASE_DONE')


def _update_ledger(version, sha, run_id, apk, assets):
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'docs', 'RELEASE_STATE.md')
    if not os.path.exists(path):
        print(f'ledger skip: {path} 不存在')
        return
    with open(path, encoding='utf-8') as f:
        content = f.read()
    if f'| v{version} ' in content:
        print(f'ledger skip: v{version} 已有记录')
        return
    asset_desc = f'{apk["name"]} ({apk["size"] // 1048576}MB)' if apk else \
        ', '.join(a['name'] for a in assets) or '（待补）'
    row = (f'| v{version} | {time.strftime("%Y-%m-%d")} | {sha[:10]} | {run_id or "—"} '
           f'| {asset_desc} | （release.py 自动回写，备注请手动补充） |')
    lines = content.splitlines()
    out = []
    inserted = False
    for line in lines:
        if not inserted and line.startswith('| v') and '|' in line[2:]:
            out.append(row)
            inserted = True
        out.append(line)
    if not inserted:
        # 找不到表格行就在「## 发版流程」前插入
        for i, line in enumerate(out):
            if line.startswith('## '):
                out.insert(i, row)
                inserted = True
                break
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write('\n'.join(out) + '\n')
    print(f'ledger updated: {os.path.normpath(path)}')
    print('提醒: 台账改动需 commit + push（不自动推送）')


def _extract_section(changelog: str, tag: str) -> str:
    lines = changelog.replace('\r', '').splitlines()
    out, inside = [], False
    for line in lines:
        if line.strip() == f'## {tag}':
            inside = True
            continue
        if inside and line.startswith('## v'):
            break
        if inside:
            out.append(line)
    # 去掉段首空行与段尾空行
    while out and not out[0].strip():
        out.pop(0)
    while out and not out[-1].strip():
        out.pop()
    return '\n'.join(out)


if __name__ == '__main__':
    main()
