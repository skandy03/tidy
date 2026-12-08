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

    # 5. 轮询
    final = None
    for i in range(args.timeout_min * 2):
        time.sleep(30)
        try:
            runs = api('GET', '/actions/workflows/build-apk.yml/runs?per_page=10',
                       token=token)['workflow_runs']
        except Exception as e:
            print(f'  poll retry: {e}')
            continue
        new = [x for x in runs if x['id'] not in known]
        if not new:
            continue
        run = new[0]
        print(f"  run {run['id']} status={run['status']} conclusion={run['conclusion']}")
        if run['status'] == 'completed':
            final = run['conclusion']
            break

    # 6. 资产与说明核对
    r = api('GET', f'/releases/tags/{tag}', token=token)
    assets = r.get('assets', []) if isinstance(r, dict) else []
    print('assets: ' + (', '.join(f"{a['name']}({a['size'] // 1048576}MB)" for a in assets) or 'none'))
    body = (r.get('body') or '').lstrip()
    print(f'body intact: {body.startswith(notes.lstrip()[:20])}')
    print('RELEASE_DONE' if final == 'success' else 'RELEASE_NOT_SUCCESS')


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
