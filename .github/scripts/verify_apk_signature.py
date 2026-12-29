# -*- coding: utf-8 -*-
"""解析 APK Signing Block v2 的 X.509 DER 证书并输出 SHA-256 指纹（仅标准库）。

用法：
    python3 .github/scripts/verify_apk_signature.py <apk> [expected-sha256]

传入 expected-sha256 时同时做指纹断言（不符则以非零码退出），供 CI
Assert APK artifacts 步调用，防签错或回退 debug 签名。
"""
import hashlib
import struct
import sys


def u32(buf, pos):
    return struct.unpack_from('<I', buf, pos)[0]


def u64(buf, pos):
    return struct.unpack_from('<Q', buf, pos)[0]


def lp_fields(buf):
    """解析一串连续的长度前缀字段 [u32 len][data]...。"""
    pos, out = 0, []
    while pos < len(buf):
        n = u32(buf, pos)
        pos += 4
        if pos + n > len(buf):
            raise ValueError('length-prefixed field out of range')
        out.append(buf[pos:pos + n])
        pos += n
    return out


def lp_seq_bytes(buf):
    """读取一个 [u32 总长][长度前缀字段...] 序列，返回字段内容列表。"""
    size = u32(buf, 0)
    if size + 4 > len(buf):
        raise ValueError('length-prefixed sequence out of range')
    return lp_fields(buf[4:4 + size])


def cert_fingerprints(data):
    m = data.rfind(b'APK Sig Block 42')
    if m < 8:
        raise ValueError('APK Signing Block magic not found')
    total = u64(data, m - 8)
    start = m + 8 - total
    if start < 0 or u64(data, start) != total:
        raise ValueError('APK Signing Block size mismatch')
    pos, end = start + 8, m - 8
    fp = []
    while pos < end:
        plen = u64(data, pos)
        pos += 8
        sid = u32(data, pos)
        val = data[pos + 4:pos + plen]
        pos += plen
        if sid == 0x7109871A:  # APK Signature Scheme v2
            for signer in lp_seq_bytes(val):
                fields = lp_fields(signer)
                if len(fields) < 3:
                    raise ValueError('unexpected signer layout')
                sdata = lp_fields(fields[0])  # signed data 的 3 个长度前缀字段
                if len(sdata) < 2:
                    raise ValueError('unexpected signed data layout')
                for der in lp_fields(sdata[1]):
                    h = hashlib.sha256(der).hexdigest().upper()
                    fp.append(':'.join(h[i:i + 2] for i in range(0, len(h), 2)))
    if pos != end:
        raise ValueError('ID-value pair traversal mismatch')
    if not fp:
        raise ValueError('no v2 signer certificate found')
    return fp


if __name__ == '__main__':
    if len(sys.argv) not in (2, 3):
        raise SystemExit('usage: verify_apk_signature.py <apk> [expected-sha256]')
    with open(sys.argv[1], 'rb') as f:
        data = f.read()
    fps = cert_fingerprints(data)
    for x in fps:
        print('cert SHA-256:', x)
    if len(sys.argv) == 3:
        expected = sys.argv[2].strip().upper()
        if expected not in fps:
            raise SystemExit('CHECK_FAIL: 正式签名证书指纹不符（疑似回退 debug 签名）')
