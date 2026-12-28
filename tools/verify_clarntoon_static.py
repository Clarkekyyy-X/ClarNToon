"""Offline integrity, cross-reference and HLSL guard checks for ClarNToon."""
from collections import Counter
from pathlib import Path
import hashlib
import json
import os
import re

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / 'Assets/ClarNToon'
SHADER = PACKAGE / 'Shader'
EDITOR = PACKAGE / 'Editor'
REF = Path(os.environ.get('CLAR_INCLUDES', ROOT / '_refs_liltoon/Includes'))
ADVANCED = """UsePorcelainSkin SkinMoisture SkinTransmission SkinVelvet SkinNormalSmooth
AdaptivePenumbra PenumbraProfile SSCSStable UnifiedLighting VertexLightFloor BacklitRecovery""".split()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    return path.read_text('utf-8-sig')


def clean(text):
    # Preserve line numbers, ignore parentheses and comment markers inside display strings.
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"', lambda m: " " + "\n"*m[0].count("\n"), text, flags=re.S)


def parse_props(block, custom):
    types = {"Int": "float", "Float": "float", "Range": "float",
             "Color": "float4", "Vector": "float4", "2D": "TEXTURE2D"}
    props, declarations = {}, {}
    for line in block.splitlines():
        if not line.strip() or line.lstrip().startswith("//"):
            continue
        m = re.fullmatch(r'\s*(?:\[[^]]+\]\s*)*(_Clar\w+)\s*\(\s*"[^"]*"\s*,\s*'
                         r'(\w+)(?:\([^()]*\))?\s*\)\s*=\s*(.+?)\s*', line)
        require(m, f"invalid property: {line}")
        key, kind, value = m.groups()
        require(kind in types and key not in props, f"{key}: unknown type or duplicate")
        props[key] = (kind, value, line.strip())
    defs = clean(custom).replace("\\\n", " ")
    for name in ("LIL_CUSTOM_TEXTURES", "LIL_CUSTOM_PROPERTIES"):
        bodies = re.findall(r"(?m)^#define\s+" + name + r"[ \t]+(.+)$", defs)
        require(len(bodies) == 1, f"missing or duplicate {name}")
        for entry in bodies[0].split(";"):
            if not entry.strip():
                continue
            pattern = (r"(TEXTURE2D)\(\s*(_Clar\w+)\s*\)" if name.endswith("TEXTURES")
                       else r"(float[234]?)\s+(_Clar\w+)")
            m = re.fullmatch(pattern, entry.strip())
            require(m, f"malformed {name}: {entry}")
            dtype, key = m.groups()
            require(key not in declarations, f"duplicate uniform {key}")
            declarations[key] = dtype
    require(Counter(re.findall(r"\b_Clar\w+", defs)) == Counter(declarations.keys()),
            "detached declaration or missing macro continuation")
    require(props.keys() == declarations.keys(), f"property mismatch: {props.keys() ^ declarations.keys()}")
    for key, (kind, _, _) in props.items():
        require(declarations[key] == types[kind], f"{key}: {kind} != {declarations[key]}")
    return props


def structure(name, text):
    require(not re.search(r"\\[ \t]+\n", text), f"{name}: whitespace after line splice")
    stack, branches = [], []
    for n, line in enumerate(clean(text).splitlines(), 1):
        loc = f"{name}:{n}"
        directive = re.match(r"\s*#\s*(\w+)", line)
        if directive:
            op = directive[1]
            if op in ("if", "ifdef", "ifndef"):
                branches.append((n, False, stack.copy()))
            elif op in ("elif", "else", "endif"):
                require(branches, f"{loc}: orphan #{op}")
                origin, seen_else, initial = branches[-1]
                require(stack == initial, f"{loc}: delimiters cross conditional from {origin}")
                if op == "endif":
                    branches.pop()
                else:
                    require(not seen_else, f"{loc}: duplicate #else or #elif after #else")
                    branches[-1] = origin, op == "else", initial
            else:
                require(op in {"include", "pragma", "define", "undef", "line", "error"}, f"{loc}: unknown #{op}")
        for char in re.findall(r"[][{}()]", line):
            if char in "([{":
                stack.append((char, n))
            else:
                require(stack and stack.pop()[0] == {")": "(", "]": "[", "}": "{"}[char],
                        f"{loc}: mismatched {char}")
    require(not stack and not branches, f"{name}: unclosed delimiters {stack} or #if {branches}")

def expression(src, pos):
    """Read one operand (including its nested argument list), never a following multiply."""
    token = re.match(r"(?:\(float\)\s*)?-?(?:[a-zA-Z_]\w*(?:\.\w+)*|\d+(?:\.\d*)?(?:e[+-]?\d+)?f?)?", src[pos:])
    end = pos + token.end()
    if end < len(src) and src[end] == "(":
        level = 0
        for j in range(end, len(src)):
            level += (src[j] == "(") - (src[j] == ")")
            if not level:
                end = j+1
                break
    return re.sub(r"\s+", "", src[pos:end])


def positive(expr):
    if re.fullmatch(r"\d+(?:\.\d*)?(?:e[+-]?\d+)?f?", expr):
        return float(expr.rstrip("f")) > 0
    if expr.startswith(("max(", "float2(", "float3(")) and expr.endswith(")"):
        args = []
        level = 0
        current = ""
        for c in expr[expr.index("(")+1:-1] + ",":
            if c == "," and level == 0:
                args.append(current)
                current = ""
            else:
                current += c
                level += (c == "(") - (c == ")")
        if expr.startswith("max("):
            return len(args) == 2 and any(positive(a) for a in args)
        return bool(args) and all(positive(a) for a in args)
    return False


# Each indirect operand requires guard evidence in the module or the host pass.
# Positive nonconstant denominators include Unity attenuation/projection contracts.
AUDIT = {
    "lenSq": "lenSq > 1e-8", "lenSqL": "lenSqL >", "lenSqOrig": "lenSqOrig > 1e-6",
    "distSq": "float4 distSq = max(", "xyLenSq": "xyLenSq > 1e-4",
    "clarOlNvsLen": "clarOlNvsLen > 1e-8", "clarOlLvsLen": "clarOlLvsLen > 1e-8",
    "(clarDitherMax+2.0)": "clarDitherMax = max(", "(fd.roughness*fd.roughness+1.0)": "fd.roughness * fd.roughness",
    "(0.987725+distSq*unity_4LightAtten0)": "float4 distSq = max(",
    "effTermW": "effTermW = max(0.015,", "span": ("float span = max(", "m = min(m, P - 0.05)"),
    "alphaMask": ("alphaMask <= 1e-4", "alphaMask > 1e-4"),
    "peak": ("peak <= 1e-5", "peak > 1e-5"),
    # Conditions protecting indirect operands in the same module.
    "fine1": "fine1 = 0.5 + 0.5 * sin(", "fine2": "fine2 = 0.5 + 0.5 * sin(",
    "(w1*w1)": "w1 = clamp(_ClarHairSpec1Width, 0.02", "(w2*w2)": "w2 = clamp(_ClarHairSpec2Width, 0.04",
    "combedLobe": "combedLobe = saturate(",
    "(headroom+softAdded*0.50)": "headroom = max(hairCeil - unpremulCol, guardEnabled ? 0.04 : 0.14)",
    "(peak+maxCap)": "maxCap = lerp(0.45, 1.40, metallic)",
    "((peak-kneeStart)+kneeSpan)": "kneeSpan = max(safeLim * 0.60, 1e-4)",
    "safeAlbedo": "safeAlbedo = max(fd.albedo, float3(0.08",
    "l0": "if (l0 <= 1e-5) return", "lenR1": "if (lenR1 <= 1e-5) return",
    "xRef": "float xRef = 0.36", "l1Len": "l1Len > 1e-4", "lumLen": "lumLen > 1e-4",
    "maxLen": "maxLen > 1e-4", "(1.0+dirGain*0.55)": "dirGain = max(fullSH - baseL0, 0.0)",
    "(headroom+rawBounce+1e-4)": "headroom = max(maxCeil - shadedCol, 0.0)",
    "(1.0+scaledSpec*0.75)": "max(_ClarGGXStrength, 0.0) * max(_ClarAddLightSpecScale, 0.0)",
    "(liveHeadroom+rawLiveBounce+1e-4)": "liveHeadroom = max(liveCeil - baseTinted, 0.0)",
    "(headroom+unpremulRimAdd+1e-4)": "rimAdd = max(rimTarget - fd.col.rgb, 0.0)",
    "r": "r = clamp(rough, 0.20", "sin2h": "sin2h = max(1.0 - NoH * NoH, 0.0078125)",
    "(headroom+safeVelvet+1e-4)": "safeVelvet = max(rawVelvet, 0.0)",
    "d": "(d > s) ? rcp", "(d+s)": "float s = max(P - k, 1e-4)",
    "a": "a = clarIsFinite1(_ClarGTContrast) ? clamp(",
    "x": "col = max(col, 0.0)", "m": "m = clarIsFinite1(_ClarGTLinearStart) ? clamp(",

    "(1.0+wrap)": "float wrap = lerp(", "(1.0+wrapRGB)": "float3 wrapRGB = wrap + sssProfile",
    "profPeak": "float profPeak = max(", "(headroom+safeSum+1e-4)": "safeSum = max(safeSum, 0.0)",
    "(float)sampleCount": "int sampleCount = (_ClarSoftShadowMode > 1.5)",
    "(float)pcfCount": "int pcfCount = (_ClarSoftShadowMode > 1.5)",
    "(float)STEPS": "const int STEPS = 10", "blockerCount": "blockerCount < 0.5",
    "vecLen": "vecLen <= 1e-4", "dominantAxis": "dominantAxis = max(0.00001,",
    "shiftedLuma": "shiftedLuma <= 1e-4", "totalLightPeak": "totalLightPeak = max(",
    "baseLuma": "float baseLuma = max(", "rawGraze": "float rawGraze = saturate(",
    "fd.nvabs": "fd.nvabs = abs(", "1.0-nvAbs": "float nvAbs = saturate(",
    "1.0-NoV": "float NoV = saturate(",
    "1.0+exp(-0.5*slope)": "float slope = lerp(",
    "1.0+exp(-(s-0.5)*slope)": "float slope = lerp(",
}
for channel in "rgb":
    AUDIT["delta."+channel] = f"delta.{channel} > 1e-5"
    AUDIT["-delta."+channel] = f"delta.{channel} < -1e-5"


def math_checks(name, text):
    src = clean(text)
    evidence = src + "\n" + clean(read(REF / "lil_pass_forward_normal.hlsl"))
    checked = 0
    for m in re.finditer(r"(?P<op>\b(?:pow|rsqrt|rcp)\s*\(\s*|/=?\s*)", src):
        op = m[0].strip()
        line = src[src.rfind("\n", 0, m.start())+1:src.find("\n", m.start())].strip()
        x = expression(src, m.end())
        valid = positive(x)
        if op.startswith("pow"):
            valid |= x.startswith(("saturate(", "abs("))
        if not valid:
            if op.startswith("rcp") and x == "1.0":
                x = re.sub(r"\s+", "", line).split("rcp(", 1)[1].split("))", 1)[0]+")"
            guards = AUDIT.get(x, ())
            if isinstance(guards, str):
                guards = (guards,)
            valid = any(guard in evidence for guard in guards)
        n = src.count("\n", 0, m.start())+1
        require(valid, f"{name}:{n} unguarded {op} operand '{x}'")
        checked += 1
    return checked


AUDIT.update({
    "d2": ("float4 d2 = max(", "d2 > 1e-4"),
    "(0.987725+scaled)": ("scaled = d2 * max(unity_4LightAtten0, 0.0)", "scaled = dSq * max(unity_4LightAtten0, 0.0)"),
    "max(d,s)": "float s = max(P - k, 1e-4)",
    "max(d,span)": "float span = max(P - k, 1e-4)",
    "(d+span)": "float span = max(P - k, 1e-4)",
    "(d+0.42)": "float d = max(peakLoad - 0.58, 0.0)",
    "min(x,m)": "col = max(col, 0.0)",
    "(float)N": "const int N = 8",
    "segLenSq": "segLenSq = max(dot(seg, seg), 1e-5)",
    "dist": "dist = sqrt(max(distSq, 1e-6))",
    "(distSq+rSq*1.25)": "R = max(_UdonClarGI_CapsuleA[i].w, 0.08)",
    "reach": "reach = max(_UdonClarGI_CapsuleB[i].w, 0.35)",
})

REFERENCE = json.loads(read(Path(__file__).with_name('reference.json')))
MODES = {'', 'Cutout', 'CutoutOutline', 'OpaqueOutline', 'OnePassTransparent',
         'OnePassTransparentOutline', 'Transparent', 'TransparentOutline',
         'TwoPassTransparent', 'TwoPassTransparentOutline'}
EXPECTED = {('Hidden/ClarNToon/'+m if m else 'ClarNToon') for m in MODES}
EXPECTED.update('Hidden/cntpass_'+mode for mode in ('opaque', 'cutout', 'transparent'))


def sha(data):
    return hashlib.sha256(data).hexdigest()


def guid(meta):
    matches = re.findall(r'(?m)^guid: ([a-f0-9]{32})$', read(meta))
    require(len(matches)==1, f'invalid GUID in {meta.name}')
    return matches[0]


def inventory():
    assets = [PACKAGE] + [p for p in PACKAGE.rglob('*') if p.suffix != '.meta']
    metas = {p.with_name(p.name+'.meta') for p in assets}
    require(metas == set(PACKAGE.rglob('*.meta')) | {PACKAGE.with_suffix('.meta')}, 'orphan meta')
    require(all(m.is_file() for m in metas), 'missing meta')
    current = {guid(m) for m in metas}
    require(len(current)==len(metas), 'duplicate GUID')
    old = set(REFERENCE['previous_guids_sha256'])
    for key in ('CLAR_OLD','CLAR_SEED'):
        if key in os.environ:
            found = {sha(guid(m).encode()) for m in Path(os.environ[key]).rglob('*.meta')}
            require(found and old == found, key+' differs from the legacy GUID inventory')
    require(old.isdisjoint(sha(g.encode()) for g in current), 'GUID reused')
    importer = '3089979ac9fdd004ba564a7e5418ee8d'
    for meta in metas:
        for ref in re.findall(r'\bguid:\s*(\w+)',read(meta)):
            require(ref in current or ref==importer, 'unresolved GUID '+ref)
        if meta.name.endswith('.lilcontainer.meta'):
            require('guid: '+importer+', type: 3' in read(meta), 'missing lilToon importer')
    for p in assets:
        if p.is_file():
            for ref in re.findall(r'\b(?:guid|GUID):\s*([0-9a-fA-F]{32})\b', read(p)):
                require(ref in current or ref==importer, 'unresolved asset GUID in '+p.name)
    for path, digest in REFERENCE['vendor_sha256'].items():
        payload=(PACKAGE/path).read_bytes()
        require(sha(payload)==digest, 'vendor modified '+path)
        if 'CLAR_SEED' in os.environ:
            require(payload==(Path(os.environ['CLAR_SEED'])/path).read_bytes(), 'vendor baseline '+path)
    if 'CLAR_LILTOON' in os.environ:
        dep=Path(os.environ['CLAR_LILTOON'])
        manifest=json.loads(read(dep/'package.json'))
        require((manifest["name"],manifest["version"])==("jp.lilxyzw.liltoon","2.4.1"),'lilToon version')
        includes=list(REF.glob('*.hlsl'))
        require(includes and all(f.read_bytes()==(dep/'Shader/Includes'/f.name).read_bytes() for f in includes),
                'mismatched lilToon headers')
        require(any(guid(p)==importer for p in (dep/'Editor').rglob('*.cs.meta')), 'lilToon importer')
        print(f'PASS lilToon 2.4.1 importer and {len(includes)} reference headers')
    print(f'PASS GUID {len(current)} unique, {len(old)} previous, overlap 0, vendor {len(REFERENCE["vendor_sha256"])}')
    return assets


def check_shader():
    block = read(SHADER/'lilCustomShaderProperties.lilblock')
    props = parse_props(block, read(SHADER/'custom.hlsl'))
    schema = '\n'.join(entry[2] for entry in props.values())
    require(sha(schema.encode())==REFERENCE['property_schema'], 'modified property type, range, default or slot')
    if 'CLAR_SEED' in os.environ:
        original=read(Path(os.environ['CLAR_SEED'])/'Shader/lilCustomShaderProperties.lilblock')
        original=original.replace('_Na','_Clar').replace('NaGI','ClarGI').replace('NaToon','ClarNToon')
        require(schema=='\n'.join(l.strip() for l in original.splitlines() if l.strip() and not l.lstrip().startswith('//')),
                'property schema differs from 6.0.0')
    require(len(props)==183 and sum(k=='2D' for k,_,_ in props.values())==3, 'schema count')
    for name in ADVANCED:
        require(float(props['_Clar'+name][1])==0, name+' must default to zero')
    container_paths = list(SHADER.glob('*.lilcontainer'))
    names = set()
    for p in container_paths:
        source = read(p)
        require(p.name.startswith(('cnts_', 'cntpass_')), 'filename '+p.name)
        name = re.search(r'^Shader "([^"]+)"',source)[1].replace('*LIL_SHADER_NAME*','ClarNToon')
        names.add(name)
        require('lilProperties "lilCustomShaderProperties.lilblock"' in source, 'property hook '+name)
        if name.startswith('Hidden/cntpass_'):
            require('lilSubShaderInsert "lilCustomShaderInsert.lilblock"' in source and
                    '#include "custom.hlsl"' in source, 'pass hook '+name)
        else:
            mode = 'cutout' if 'Cutout' in name else 'transparent' if 'Transparent' in name else 'opaque'
            require('lilPassShaderName "Hidden/cntpass_'+mode+'"' in source and
                    'CustomEditor "*LIL_EDITOR_NAME*"' in source,'pass binding '+name)
    require(len(container_paths)==13 and names==EXPECTED,'container names '+str(names ^ EXPECTED))
    data=read(SHADER/'lilCustomShaderDatas.lilblock')
    substitutions='\n'.join(line.strip() for line in data.splitlines() if '#pragma' in line)
    require(sha(substitutions.encode())==REFERENCE['container_pragma_sha256'], 'container pragma changes')
    for token in ('ShaderName "ClarNToon"', 'EditorName "lilToon.ClarNToonInspector"',
                  'InsertPassPost "cntpass" "ClarHairShadowPass.lilblock"', 'InsertUsePassPre "ClarHairShadowUsePass.lilblock"'):
        require(token in data, token)
    includes=re.findall(r'#include "([^"]+)"',read(SHADER/'lilCustomShaderInsert.lilblock'))
    require(includes[-1]=='custom_insert.hlsl' and Counter(includes)==Counter(
        p.name for p in SHADER.glob('*.hlsl') if p.name!='custom.hlsl'), 'disconnected HLSL')
    print(f'PASS {len(props)} properties, 3 texture slots, 11 zero defaults, 13 containers, {len(includes)} includes')
    return props


def check_sources(assets,props):
    files = [p for p in assets if p.suffix in ('.cs','.hlsl','.shader','.lilblock','.asmdef','.lilcontainer')]
    hlsl = []
    math_total = 0
    for p in files:
        src = read(p)
        if p.name=='ClarNToonAvatarTool.cs':
            src=src.replace('private const string LegacyRoot = "NaToon";','').replace('private const string LegacyPrefix = "_Na";','')
        require(not re.search(r'NaToon|NATOON|_Na[A-Z]|_UdonNaGI|\bNaGI|\bna[A-Z_]|\bNA_|\bntpass_|\bnts[._]|com\.natoon',p.name+src),
                'conflicting symbol in '+p.name)
        if p.suffix in ('.hlsl','.shader','.lilblock','.lilcontainer'):
            hlsl.append(src)
            structure(p.name,src)
            if p.suffix in ('.hlsl','.shader') or p.name=='ClarHairShadowPass.lilblock':
                math_total+=math_checks(p.name,src)
                require(not re.search(r'\bnormalize\s*\(',clean(src)), 'unsafe normalize in '+p.name)
        if p.suffix=='.cs':
            require(p.stem.startswith(('ClarGI','ClarNToon')) and 'class '+p.stem in src, 'type mismatch '+p.name)
            for symbol in re.findall(r'\b(?:class|enum|struct|interface)\s+(\w+)',clean(src)):
                require(symbol.startswith(('ClarGI','ClarNToon')), 'type namespace '+symbol)
            for menu in re.findall(r'\[MenuItem\("([^"]+)"',src):
                require(menu.startswith('ClarNToon/'),menu)
    source = '\n'.join(hlsl)
    require(not re.search(r'\b(?:new\s+Light\s*\(|AddComponent\s*<\s*(?:UnityEngine\.)?Light\s*>)',
                          clean('\n'.join(read(f) for f in files if f.suffix=='.cs'))), 'created avatar light')
    actual=set(re.findall(r'\b_Clar\w+',clean(source)))
    require(actual==set(props), 'unbound property '+str(actual ^ set(props)))
    calls=set(re.findall(r'\b(clar\w+)\s*\(',clean(source)))
    definitions=set(re.findall(r'(?m)^\s*(?:inline\s+)?(?:void|bool|float\d?|fixed4|half\d?|Clar\w+|v2f|clarHairV2F)\s+(clar\w+)\s*\(',clean(source)))
    require(not calls-definitions, 'undefined calls '+str(calls-definitions))
    pragmas=Counter(re.findall(r'(?m)^\s*#pragma\s+((?:multi_compile|shader_feature)[^\n]*)',clean(source)))
    if 'CLAR_SEED' in os.environ:
        base=Path(os.environ['CLAR_SEED'])
        old='\n'.join(read(p) for p in base.rglob('*') if p.suffix in ('.hlsl','.lilblock','.shader','.lilcontainer'))
        require(pragmas==Counter(re.findall(r'(?m)^\s*#pragma\s+((?:multi_compile|shader_feature)[^\n]*)',clean(old))),
                'variant keyword changes')
    require(dict(pragmas)==REFERENCE['pragmas'], 'unrecognized keyword changes')
    depth=read(SHADER/'clar_depth_utils.hlsl')
    require(depth.count('unity_4LightPosX0')==1 and 'struct ClarVertexLightCache' in depth, 'unpack')
    for name in ('sscs','hair_specular','stockings','multilight','colored_outline'):
        src=read(SHADER/f'clar_{name}.hlsl')
        require('ClarVertexLightCache lights' in src and 'lights.ray[' in src and 'unity_4LightPos' not in clean(src),name)
    for token in ('clarSceneFloor()', '_UdonForceSceneLighting', 'clarFinishLighting(fd.col.rgb)',
                  'clarDepthViewValid()', 'clarIsInsideStereoEyeUV', 'clarStereoSampleBounds()', 'clarReceiverConfidence(',
                  'clarPrepareLocalCurve(', 'clarLocalDiffuse(', 'clarBoundProbe(',
                  'clarGatherVolumePoints(', 'clarConsiderContactLight(', 'clarPenumbraProfile()', 'clarPorcelainChroma('):
        require(token in source,token)
    print(f'PASS {len(files)} sources, {len(calls)} functions, {math_total} math operands, keyword delta 0')


def check_editor(props):
    inspector=read(EDITOR/'ClarNToonInspector.cs')
    styles=read(EDITOR/'ClarNToonStylePresets.cs')
    workbench=read(EDITOR/'ClarNToonAcceptanceWindow.cs')
    tool=read(EDITOR/'ClarNToonAvatarTool.cs')
    fields=Counter(re.findall(r'\bMaterialProperty\s+(_Clar\w+)\s*;',inspector))
    binds=Counter(re.findall(r'(_Clar\w+)\s*=\s*FindProperty\("\1",\s*props,\s*false\)',inspector))
    require(fields==binds==Counter(props.keys()),'Inspector fields or bindings')
    property_literals=set(re.findall(r'"(_Clar\w+)"','\n'.join(read(p) for p in EDITOR.glob('*.cs'))))
    property_literals.discard('_ClarNToon')  # filename suffix for cloned assets
    require(not property_literals-set(props),'Editor references unknown properties '+str(property_literals-set(props)))
    controls=clean(styles).count('SetF(')
    require(controls>0 and 'ApplyCoreEnhancements(' in styles and 'ApplyShadowModes(' in styles,'style application')
    reset=styles.split('public static void DisableAllClarNToonFeatures(',1)[1].split('public static void ApplyMultiLightBlendMode',1)[0]
    zeros=set(re.findall(r'SetF\(m, "(_Clar\w+)", 0f\)',reset))
    for key in ADVANCED:
        require('"_Clar'+key+'"' in workbench and '_Clar'+key in zeros,'missing control or reset '+key)
    require(len(zeros)==36 and all(k in zeros for k in props if k.startswith('_ClarUse')), 'feature reset incomplete')
    for key in ('GetTextureOffset','GetTextureScale','GetVector','GetColor','GetInteger','GetFloat',
                'SetTextureOffset','SetTextureScale','SetVector','SetColor','SetInteger','SetFloat',
                'Undo.RecordObject','RestoreOriginalMaterials','CopyLegacyProperties','RenameSavedProperties',
                'm_SavedProperties.','Assets/ClarNToon_Materials'):
        require(key in tool,key)
    for p in PACKAGE.rglob('*.asmdef'):
        require(p.stem==json.loads(read(p))['name'] and p.stem in ('ClarNToon.Editor','ClarNToon.WorldGI'),p.name)
    print(f'PASS {len(binds)} Inspector bindings, {len(zeros)} reset fields, typed migration and restore')


def metadata():
    j=json.loads(read(PACKAGE/'package.json'))
    required=dict(name='com.clarntoon.shader',displayName='ClarNToon',version='1.0.0',license='Unlicense',
                  author={'name':'Clarkeyyy & ClarNToon Contributors'},repository='https://github.com/Clarkekyyy-X/ClarNToon',
                  vpmDependencies={'jp.lilxyzw.liltoon':'>=2.4.1'})
    require(all(j[k]==v for k,v in required.items()) and 'legacyFolders' not in j,'package metadata')
    for f in ('LICENSE','THIRD_PARTY_NOTICES.md'):
        require(read(ROOT/f)==read(PACKAGE/f),f+' copies')
    require(sha(read(ROOT/'LICENSE').encode())==REFERENCE['license'],'Unlicense text')
    notices=read(ROOT/'THIRD_PARTY_NOTICES.md')
    for term in ('lilToon','MIT','BSD-3','VRC Light Volumes/LICENSE.md','LTCGI/LICENSE.md','NaToon','Kajiya','Heitz'):
        require(term in notices,term)
    for p in (ROOT/'README.md',PACKAGE/'README.md',ROOT/'CHANGELOG.md',ROOT/'docs/ARCHITECTURE.md'):
        require('ClarNToon' in read(p),p.name)
    for folder in (ROOT/'tools',PACKAGE,ROOT/'docs',ROOT):
        for p in (folder.glob('*') if folder==ROOT else folder.rglob('*')):
            if p.is_file() and p.suffix not in ('.pyc','.unitypackage'):
                require(not re.search(r'(?i)(?:\b[a-z]:[\\/](?!/)|[/\\]Users[/\\]|[/\\]Desktop[/\\])',read(p)),
                        'local path '+p.name)
    print('PASS manifest, license, notices, documentation, local-path scan')


if __name__=='__main__':
    files=inventory()
    properties=check_shader()
    check_sources(files,properties)
    check_editor(properties)
    metadata()
    print('PASS 5/5 static suites')

