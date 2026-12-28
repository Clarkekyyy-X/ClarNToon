"""Publish only measured counters, variant labels and numeric readbacks, never raw Editor logs."""
from pathlib import Path
from contextlib import redirect_stdout
import hashlib
import io
import math
import re
import struct
import sys
import tarfile

from clarntoon_dx11_smoke import CASES
from run_unity import ROOT, PROJECT, PACKAGE, check_mirror
import verify_clarntoon_static as static
from verify_clarntoon_static import require
from verify_package import verify


def log(name):
    data = Path(name).read_bytes()
    return data.decode('utf-16' if data.startswith((b'\xff\xfe', b'\xfe\xff')) else 'utf-8-sig',
                       errors='replace').replace('\r', '')


def reduction(a, b):
    return f'{1-b/a:.2%}'


def pixels(brand, index):
    buf = (PROJECT/f'frame-{brand}-{index}.bin').read_bytes()
    require(len(buf)==96*96*16, 'Invalid readback size')
    rgb = [x for pixel in struct.iter_unpack('<4f', buf) for x in pixel[:3]]
    require(all(map(math.isfinite, rgb)), 'Non-finite RGB')
    return rgb


def report(dx_log):
    dest = ROOT/'dist'/PACKAGE
    checks = io.StringIO()
    with redirect_stdout(checks):
        verify(dest)
        props = static.check_shader()
        static.check_sources([static.PACKAGE, *static.PACKAGE.rglob('*')], props)
        static.check_editor(props)
        static.metadata()
    lines = [s for s in checks.getvalue().splitlines() if s.startswith('PASS ')]
    print(*lines, sep='\n')
    check_mirror(static.PACKAGE,PROJECT/'Assets/ClarNToon')
    require(static.PACKAGE.with_suffix('.meta').read_bytes()==(PROJECT/'Assets/ClarNToon.meta').read_bytes(),
            'Installed folder metadata differs')
    digest = hashlib.sha256(dest.read_bytes()).hexdigest()
    require((PROJECT/'validated.txt').read_text().strip()==digest, 'Stale export')
    with tarfile.open(dest, 'r:gz') as native:
        entries = len(native.getmembers())
    before, after, unity, unpack, install = [log(PROJECT/(name+'.log')) for name in ('before','after','verify','install','reopen')]
    require('CLAR install done' in install, 'Standalone import incomplete')
    for stage in (before, after, unity, unpack, install):
        require('Exiting batchmode successfully' in stage and
                not re.search(r'\b(?:error|warning) CS\d+|Shader (?:error|warning) in', stage), 'Unity diagnostics')
    require('CLAR verify done' in unity and 'CLAR assembly coexistence OK' in unity, 'Editor suite incomplete')
    n, total = map(int, re.findall(r'CLAR (?:render and )?editor assertions=(\d+)', unity))
    mapped = int(re.search(r'CLAR migration properties=(\d+)',unity)[1])
    modes, reset = map(int, re.search(r'CLAR stock modes=(\d+) reset fields=(\d+)',unity).groups())
    shaders = re.findall(r'^CLAR compiled ([\w /()_+.-]+) passes=(\d+)$', unity, re.M)
    passes = sum(int(num) for _,num in shaders)
    require(len(shaders)==16 and f'supported=16 passes={passes} errors=0 warnings=0' in unity, 'Missing shaders')
    dx = log(dx_log)
    cases = {(int(r),flags): (int(size.replace(',','')), int(old.replace(',','')) if old else None)
             for r,flags,size,old in re.findall(
                 r'^PASS (\d) ([A-Z_0-9 ]+) = ([\d,]+) B(?: \(compiled seed ([\d,]+) B, [^)]+\))? \[',dx,re.M)}
    require(set(cases)==set(CASES), 'Incomplete FXC matrix')
    require(sum(old is not None for _,old in cases.values())==4, 'Recompile all four controls with CLAR_SEED')
    probes = int(re.search(r'PASS (\d+) folded HLSL probes', dx)[1])
    require(f'PASS {len(cases)}/{len(cases)} ps_5_0 /WX, {probes} probes' in dx, 'FXC run incomplete')

    out = ['# ClarNToon 1.0.0 验证记录', '',
           f'Unity 原生包 `{PACKAGE}` 共 {dest.stat().st_size:,} 字节，含 {entries} 个归档条目。', '',
           f'SHA-256 `{digest}`', '',
           f'共通过 {total:,} 条断言，其中 Editor {n:,} 条，渲染与帧对照 {total-n} 条。'
           f'覆盖 {modes} 种原生材质、{mapped:,} 次旧版属性迁移比对与 {reset} 个归零字段。', '',
           f'13 个容器 Shader 和 3 个 WorldGI Shader 共检查 {passes} 个 Pass，支持状态全部为真。'
           'C# 和 Shader 编译错误与警告均为零。移除两套源码并重建 Library 后，Unity 原生导入成功。'
           '重启后两个程序集与 16 个 Shader 均可加载，文件与元数据逐字节一致。', '',
           '## 静态检查与包审计', '', '```text', *lines, '```', '',
           '## Unity 冷缓存对照', '',
           '两次启动各自创建 Library。按表中顺序同步预热及绘制，单位为秒。详见[测试边界](ARCHITECTURE.md)。', '',
           '| ForwardBase | 6.0.0 | 1.0.0 | 耗时降幅 |','| --- | ---: | ---: | ---: |']
    for label,pattern in [('四灯',r'warmup DIRECTIONAL VERTEXLIGHT_ON '),
                          ('四灯加屏幕阴影',r'warmup DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN '),
                          ('首次绘制与回读',r'render 0 ')]:
        a,b=(float(re.search(pattern+r'([\d.]+)s',stage)[1]) for stage in (before,after))
        out.append(f'| {label} | {a:.4f} | {b:.4f} | {reduction(a,b)} |')

    out+=['','## GPU 浮点回读','',
          '每帧按 96 × 96 的 RGB 共 27,648 个分量统计绝对值。表中“—”表示该项没有旧版对照。','',
          '| 场景 | 旧版峰值 | 新版峰值 | 最大绝对差 | 均方根误差 |',
          '| --- | ---: | ---: | ---: | ---: |']
    frames = ['方向光与四灯','仅方向光','黑房','黑房与高阶选项','镜面边缘光','强制场景光照',
              '黑房与扩展材质叠加','仅四灯','双零增益','ClarGI 向量','探针权重为零','ClarGI 纹理',
              '全黑探针纹理','正交深度','镜面与深度','ForwardAdd 点光']
    for i,label in enumerate(frames):
        rgb = pixels('ClarNToon',i)
        peak = max(map(abs,rgb))
        require((peak==0) == (i in {2,3,4,5,6,8,10,12}), 'Unexpected peak in '+label)
        if i>=3:
            out.append(f'| {label} | — | {peak:.9g} | — | — |')
            continue
        base = pixels('NaToon',i)
        err = [abs(a-b) for a,b in zip(base,rgb)]
        rms = math.sqrt(math.fsum(v*v for v in err)/len(err))
        out.append(f'| {label} | {max(map(abs,base)):.9g} | {peak:.9g} | {max(err):.9g} | {rms:.9g} |')
    out+=['','## Unity Shader','',
          '统计活动 SubShader 中每个 Pass 的默认材质编译检查。共享的 UsePass 按每个入口分别计数。','',
          '| Shader | Pass 数 |','| --- | ---: |']
    out += [f'| `{name}` | {num} |' for name,num in sorted(shaders)]
    out+=['','## DX11 离线矩阵','',
          f'使用 `ps_5_0 /WX` 编译 {len(cases)} 组，另有 {probes} 个常量折叠探针。表中为 SHDR/SHEX 段字节数。'
          '测试宏只供离线编译器使用。四项对照都从旧源码重编。','',
          '| LIL_RENDER | 测试条件 | 6.0.0 | 1.0.0 | 体积降幅 |','| ---: | --- | ---: | ---: | ---: |']
    for r,flags in CASES:
        size,old = cases[r,flags]
        baseline = f'{old:,}' if old else '—'
        change = reduction(old,size) if old else '—'
        out.append(f'| {r} | `{flags}` | {baseline} | {size:,} | {change} |')
    docs=ROOT/'docs'
    docs.mkdir(exist_ok=True)
    (docs/'VERIFICATION.md').write_text('\n'.join(out)+'\n',encoding='utf-8',newline='\n')
    print('PASS release measurements recorded')


if __name__=='__main__':
    report(sys.argv[1])
