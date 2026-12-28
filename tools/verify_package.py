"""Audit native Unity exports in memory. Never extracts archive-supplied paths."""
from collections import Counter
from pathlib import Path, PurePosixPath
import hashlib
import re
import sys
import tarfile
from verify_clarntoon_static import ROOT, PACKAGE, inventory, guid, require


def verify(path):
    expected={p.relative_to(ROOT).as_posix():p for p in inventory()}
    seen=set()
    groups={}
    with tarfile.open(path,'r:gz') as archive:
        members=archive.getmembers()
        for item in members:
            name=item.name.removeprefix('./')
            if not name or name=='.':
                require(item.isdir(),'invalid tar root')
                continue
            parts=PurePosixPath(name).parts
            require(len(parts) in (1,2) and re.fullmatch('[0-9a-f]{32}',parts[0]), 'unexpected member '+name)
            group=groups.setdefault(parts[0],{})
            if item.isdir():
                require(len(parts)==1,'nested archive directory')
                continue
            require(item.isfile() and len(parts)==2 and parts[1] in ('asset','asset.meta','pathname','preview.png'),
                    'unexpected archive file '+name)
            require(parts[1] not in group,'duplicate member '+name)
            group[parts[1]]=archive.extractfile(item).read()
    for key,group in groups.items():
        require({'pathname','asset.meta'} <= group.keys(), 'missing metadata '+key)
        name=group['pathname'].decode('utf-8-sig').rstrip('\x00\r\n')
        require(name not in seen and name in expected, 'unexpected or duplicate Unity asset '+name)
        source=expected[name]
        # Unity may include the exported directory itself with only its .meta.
        require(name.startswith('Assets/ClarNToon/') or (source==PACKAGE and source.is_dir()),name)
        seen.add(name)
        source_meta=source.with_name(source.name+'.meta')
        require(key==guid(source_meta), 'GUID directory mismatch '+name)
        require(group['asset.meta']==source_meta.read_bytes(), 'metadata changed '+name)
        meta=group['asset.meta'].decode('utf-8-sig')
        require(re.search(r'(?m)^guid: '+key+r'\s*$',meta),'meta GUID '+name)
        if source.is_file():
            require(source.read_bytes()==group.get('asset'), 'source bytes differ '+name)
        else:
            require(not group.get('asset') and 'folderAsset: yes' in meta, 'invalid folder '+name)
    missing=set(expected)-seen-{'Assets/ClarNToon'}
    require(not missing, 'missing '+str(missing))
    files=[p for p in expected.values() if p.is_file()]
    counts=Counter(p.suffix for p in files)
    require(counts['.lilcontainer']==13 and counts['.hlsl']==19 and counts['.cs']==14,'unexpected source inventory')
    require(all(p.parent.name in ('Editor','Scripts','UdonSharp') for p in files if p.suffix=='.cs'),
            'unexpected C# location')
    for required in ('LICENSE','THIRD_PARTY_NOTICES.md','README.md','package.json'):
        require('Assets/ClarNToon/'+required in seen, 'missing '+required)
    print(f'PASS {len(members)} tar entries, {len(seen)} GUIDs, {len(files)} files, {len(seen)-len(files)} folders')
    print(f'PASS {counts[".lilcontainer"]} containers, {counts[".hlsl"]} HLSL, {counts[".cs"]} C#, 0 foreign paths')
    print(f'PASS {len(files)} source files and {len(seen)} metadata files byte-identical')
    print(f'{path.stat().st_size:,} B SHA-256 {hashlib.sha256(path.read_bytes()).hexdigest()}')


if __name__=='__main__':
    verify(Path(sys.argv[1]) if len(sys.argv)>1 else ROOT/'dist/ClarNToon-v1.0.0.unitypackage')
