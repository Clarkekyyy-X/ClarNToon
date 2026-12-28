"""Run one phase inside the disposable verification project. Paths come from the environment."""
from pathlib import Path
import json
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
HERE = ROOT / "tools"
PROJECT = Path(tempfile.gettempdir()) / "ClarNToon_BuildVerify"
STOCK = "jp.lilxyzw.liltoon"
PACKAGE = "ClarNToon-v1.0.0.unitypackage"

def cleanup():
    """Remove only the managed temporary project after a verified native export."""
    root = Path(tempfile.gettempdir()).resolve()
    target = PROJECT.resolve(strict=True)
    if (target != root / "ClarNToon_BuildVerify" or target.parent != root or
            not (target/".clar-verify").is_file() or (target/"Temp/UnityLockfile").exists()):
        raise RuntimeError("Unmanaged project path or open Editor")
    digest = hashlib.sha256((ROOT/"dist"/PACKAGE).read_bytes()).hexdigest()
    if (target/"validated.txt").read_text().strip() != digest:
        raise RuntimeError("Export missing or changed since validation")
    shutil.rmtree(target)
    if PROJECT.exists():
        raise RuntimeError("Temporary project remains")
    print("PASS temporary project removed")


def copytree(source, target):
    if not target.resolve().is_relative_to(PROJECT.resolve()) or target.resolve()==PROJECT.resolve():
        raise RuntimeError("Refusing to replace anything outside the disposable project")
    if target.exists():
        shutil.rmtree(target)
    shutil.copytree(source, target)

def check_mirror(source, mirror):
    snapshot = {p.relative_to(source) for p in source.rglob("*") if p.is_file()}
    actual = {p.relative_to(mirror) for p in mirror.rglob("*") if p.is_file()}
    if snapshot != actual or any((source / p).read_bytes() != (mirror / p).read_bytes() for p in snapshot):
        raise ValueError("Temporary copy differs from the requested input: " + mirror.name)


def check_compilations(stage):
    # Confirm a cache miss in the worker log, independently of SVC.isWarmedUp.
    folder = "NaToon" if stage == "before" else "ClarNToon"
    matches = set()
    for worker in (PROJECT/"Logs").glob("shadercompiler*.log"):
        for line in worker.read_text("utf-8",errors="replace").splitlines():
            if f"file=Assets/{folder}/Shader/" not in line or " pass=FORWARD " not in line:
                continue
            if " platform=d3d11 " not in line or " ok=1 " not in line:
                continue
            keywords = re.search(r" uKW=(.*?) dKW=",line)
            shader_stage = re.search(r" type=(Vertex|Fragment) ",line)
            if keywords and shader_stage:
                matches.add((shader_stage[1], frozenset(keywords[1].split())))
    for key in ("DIRECTIONAL VERTEXLIGHT_ON", "DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN"):
        # BRP supplies VERTEXLIGHT_ON only to the vertex compiler. The
        # fragment reads the interpolated availability flag in both programs.
        vertex = frozenset(key.split())
        fragment = vertex - {"VERTEXLIGHT_ON"}
        if ("Vertex",vertex) not in matches or ("Fragment",fragment) not in matches:
            raise RuntimeError("Cold D3D11 compilation not observed: "+key)
        print("PASS D3D11 vertex + fragment compiled", key)


def prepare(stage):
    marker = PROJECT / ".clar-verify"
    if PROJECT.exists() and (not marker.is_file() or PROJECT.resolve() != Path(tempfile.gettempdir()).resolve() / PROJECT.name):
        raise RuntimeError("Unmanaged project path")
    if not PROJECT.exists():
        PROJECT.mkdir()
        marker.touch()
    lock = PROJECT/"Temp/UnityLockfile"
    if lock.exists():
        # Failed batch methods can leave a stale file. An active Editor
        # keeps the Windows handle open with exclusive sharing.
        try:
            with lock.open("rb+"):
                pass
        except PermissionError as exc:
            raise RuntimeError("Editor still running in the disposable project") from exc
    if stage=="install":
        from verify_package import verify
        package=ROOT/"dist"/PACKAGE
        if (PROJECT/"validated.txt").read_text().strip()!=hashlib.sha256(package.read_bytes()).hexdigest():
            raise ValueError("Run verify on this build before testing installation")
        verify(package)
    mirror = PROJECT / "Local" / STOCK
    source = Path(os.environ["CLAR_LILTOON"])
    stock = json.loads((source/"package.json").read_text("utf-8-sig"))
    if (stock["name"],stock["version"]) != (STOCK,"2.4.1"):
        raise ValueError("Expected lilToon 2.4.1")
    if not mirror.exists():
        copytree(source, mirror)
    # Keep Unity away from the dependency's original project, even on first import.
    check_mirror(source, mirror)
    base = PROJECT/"Reference"
    seed=Path(os.environ['CLAR_SEED'])
    if json.loads((seed/"package.json").read_text("utf-8-sig"))["version"]!="6.0.0":
        raise ValueError("Expected original 6.0.0 sources")
    if not base.exists():
        copytree(seed, base)
    check_mirror(seed, base)
    # The standalone test needs a fresh asset database and compiler graph too.
    if stage in ("before","after","install"):
        for name in ("Library","Temp","obj","Logs","ProjectSettings","UserSettings","Packages"):
            d = PROJECT/name
            if d.is_dir():
                shutil.rmtree(d)
    packages = PROJECT / "Packages"
    packages.mkdir(exist_ok=True)
    modules = ("animation audio imgui jsonserialize physics particlesystem ui unitywebrequest "
               "unitywebrequesttexture unitywebrequestaudio imageconversion terrain xr cloth wind video")
    deps = {"com.unity.modules."+mod:"1.0.0" for mod in modules.split()}
    deps[STOCK] = "file:../Local/"+STOCK
    (packages/"manifest.json").write_text(json.dumps({"dependencies":deps}),"utf-8")
    settings = PROJECT/"ProjectSettings"
    settings.mkdir(exist_ok=True)
    (settings/"ProjectVersion.txt").write_text("m_EditorVersion: 2022.3.22f1\n")
    (settings/"ProjectSettings.asset").write_text("%YAML 1.1\n%TAG !u! tag:unity3d.com,2011:\n--- !u!129 &1\nPlayerSettings:\n  m_ObjectHideFlags: 0\n  serializedVersion: 26\n  m_ActiveColorSpace: 1\n")
    assets = PROJECT/"Assets"
    if stage=="verify":
        for folder in ("Synthetic","ClarNToon_Materials"):
            if (assets/folder).is_dir():
                shutil.rmtree(assets/folder)
                (assets/(folder+".meta")).unlink(missing_ok=True)
    elif assets.exists():
        shutil.rmtree(assets)
    editor = assets/"Editor"
    editor.mkdir(parents=True,exist_ok=True)
    if stage=="install":
        # The install test has no compile-time reference to either package.
        shutil.copy2(HERE/"ClarInstall.cs",editor)
        return None
    shutil.copy2(HERE/"ClarBenchmark.cs",editor)
    if stage in ("before","verify") and not (assets/"NaToon").exists():
        copytree(base, assets/"NaToon")
    if stage != "before":
        copytree(ROOT/"Assets/ClarNToon",assets/"ClarNToon")
        shutil.copy2(ROOT/"Assets/ClarNToon.meta",assets)
    if stage=="verify":
        (PROJECT/"validated.txt").unlink(missing_ok=True)
    if stage!="before":
        shutil.copy2(HERE/"ClarVerify.cs",editor)
    return "ClarVerify.Run" if stage=="verify" else "ClarBenchmark.Run"

if __name__=="__main__":
    stage = sys.argv[1]
    if stage=="clean":
        cleanup()
        sys.exit(0)
    if stage not in ("before","after","verify","install"):
        raise ValueError("Choose before, after, verify, install or clean")
    method = prepare(stage)
    dest = ROOT/"dist"/PACKAGE
    dest.parent.mkdir(exist_ok=True)
    phases=[(stage,method,dict(verify="verify",install=None).get(stage,"benchmark"))]
    if stage=="install":
        phases.append(("reopen","ClarInstall.Check","install"))
    lines=[]
    for phase,method,expected in phases:
        log = PROJECT/(phase+".log")
        command = ["-executeMethod",method] if method else ["-importPackage",str(dest)]
        result = subprocess.run([os.environ["CLAR_UNITY"],"-batchmode","-quit","-force-d3d11",
            "-projectPath",str(PROJECT),*command,"-logFile",str(log),
            "-logShaderCompilation"],
            env=dict(os.environ,CLAR_STAGE=stage,CLAR_EXPORT=dest.as_posix()),cwd=PROJECT)
        current=log.read_text("utf-8",errors="replace").splitlines()
        for line in current:
            if "CLAR " in line or "error CS" in line or "warning CS" in line or "Exception:" in line:
                print(line)
        if result.returncode or not any("Exiting batchmode successfully" in l for l in current):
            sys.exit(result.returncode or 1)
        if expected and not any("CLAR "+expected+" done" in l for l in current):
            sys.exit(result.returncode or 1)
        if phase=="install":
            if not (PROJECT/"Assets/ClarNToon/package.json").is_file():
                sys.exit("Native import incomplete")
            print("PASS native Unity package import")
        lines.extend(current)
    diagnostics = [l for l in lines if re.search(r'\b(?:error|warning) CS\d+|Shader (?:error|warning) in',l)]
    if stage!="before":
        for worker in (PROJECT/"Logs").glob("shadercompiler*.log"):
            for line in worker.read_text("utf-8",errors="replace").splitlines():
                issue = re.search(r'error: \d+ plat \d+ at Assets/ClarNToon/.*',line)
                if issue:
                    diagnostics.append(issue[0])
                    print(issue[0])
    if diagnostics:
        sys.exit("Compilation diagnostics present")
    print("PASS C# and shader log diagnostics = 0")
    if stage in ("before","after"):
        check_compilations(stage)
    if stage == "verify":
        from verify_package import verify
        verify(dest)
        (PROJECT/"validated.txt").write_text(hashlib.sha256(dest.read_bytes()).hexdigest())
    if stage == "install":
        check_mirror(ROOT/"Assets/ClarNToon",PROJECT/"Assets/ClarNToon")
        if (ROOT/"Assets/ClarNToon.meta").read_bytes()!=(PROJECT/"Assets/ClarNToon.meta").read_bytes():
            raise ValueError("Installed root metadata mismatch")
        print("PASS installed folder and metadata byte-identical")
