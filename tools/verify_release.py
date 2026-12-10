#!/usr/bin/env python3
"""Check the actual delivery archives and apply their Git patch to the base."""
from pathlib import Path
import argparse, hashlib, io, json, subprocess, tarfile, tempfile, zipfile

def main():
    p=argparse.ArgumentParser()
    p.add_argument('directory',type=Path)
    p.add_argument('--repo',type=Path,default=Path(__file__).resolve().parents[1])
    p.add_argument('--output',type=Path)
    p.add_argument('--snapshot-only',action='store_true',help='Allow the live worktree to have changed since a QA build')
    args=p.parse_args()
    build=json.loads((args.directory/'build-record.json').read_text())
    version=build['version']; results={'version':version,'build':build,'archives':{}}
    for name,expected in build['artifacts'].items():
        data=(args.directory/name).read_bytes()
        assert len(data)==expected['bytes'],name
        assert hashlib.sha256(data).hexdigest()==expected['sha256'],name
    pc_name=f'KAIRO-{version}-PC-Update.zip'
    gh_name=f'KAIRO-{version}-GitHub-Update.zip'
    for name,manifest in [(pc_name,'APP-MANIFEST.sha256'),(gh_name,'MANIFEST.sha256')]:
        with zipfile.ZipFile(args.directory/name) as z:
            assert z.testzip() is None
            names=z.namelist()
            assert len(set(names))==len(names)
            checked=set()
            for line in z.read(manifest).decode('utf-8').splitlines():
                digest,rel=line.split('  ',1)
                assert not rel.startswith('/') and '..' not in Path(rel).parts
                assert rel not in checked
                assert hashlib.sha256(z.read(rel)).hexdigest()==digest,rel
                checked.add(rel)
            assert checked==set(names)-{manifest}
            results['archives'][name]={'files':len(names),'hashes_verified':len(checked),'crc':'passed'}
    with tarfile.open(args.directory/'KAIRO-Patch.tar.gz') as t, zipfile.ZipFile(args.directory/pc_name) as pc:
        names=[x.name for x in t.getmembers()]
        assert len(set(names))==len(names)
        for m in t.getmembers():
            assert m.isfile(),m.name
            assert not m.name.startswith('/') and '..' not in Path(m.name).parts
            if m.name=='kairo-modules/r6.5-system/.kairo-system-bridge':
                assert t.extractfile(m).read()==(version+'\n').encode()
            else:
                rel=m.name.replace('kairo-modules/r6.5-system/','kairo-modules/system/',1)
                assert t.extractfile(m).read()==pc.read(rel),rel
                if rel=='kairo-modules/system/assets/kairo-jams-peer':
                    assert m.mode & 0o111, 'Linux Jams peer must be executable after Sync'
        assert not any(n.startswith('kairo-modules/system/') for n in names)
        assert len(names)==build['application_files']+1
        results['bridge']={'files':len(names),'exact_pc_payload':True,'single_tree':True}
    with zipfile.ZipFile(args.directory/gh_name) as gh:
        source={n[len('source/'):]:gh.read(n) for n in gh.namelist() if n.startswith('source/')}
        assert gh.read('release-assets/'+pc_name)==(args.directory/pc_name).read_bytes()
        assert gh.read('release-assets/KAIRO-Patch.tar.gz')==(args.directory/'KAIRO-Patch.tar.gz').read_bytes()
        with zipfile.ZipFile(args.directory/pc_name) as pc:
            for rel,data in source.items():
                if rel=='scripts/kairo.lua' or rel.startswith('kairo-modules/system/'):
                    assert pc.read(rel)==data,('PC payload differs from source',rel)
                if not args.snapshot_only:
                    assert (args.repo/rel).read_bytes()==data,('Source snapshot differs from worktree',rel)
        with tempfile.TemporaryDirectory(prefix='kairo-patch-check-') as tmp:
            target=Path(tmp)/'checkout';target.mkdir()
            tar_bytes=subprocess.check_output(['git','-C',str(args.repo),'archive',build['base_revision']])
            with tarfile.open(fileobj=io.BytesIO(tar_bytes)) as t:
                for m in t.getmembers():
                    assert not m.issym() and not m.islnk()
                t.extractall(target,filter='data')
            def git(*cmd):
                return subprocess.run(['git','-C',str(target),*cmd],check=True,capture_output=True)
            git('init','-q');git('config','core.autocrlf','false');git('add','--all')
            patch=Path(tmp)/'changes.patch';patch.write_bytes(gh.read(f'KAIRO-{version}-changes.patch'))
            git('apply','--check','--index',str(patch));git('apply','--index',str(patch))
            tracked=set(git('ls-files','-z').stdout.decode().rstrip('\0').split('\0'))
            assert tracked==set(source),(tracked-set(source),set(source)-tracked)
            for rel,data in source.items():
                assert (target/rel).read_bytes()==data,('Applied source differs',rel)
            assert not (target/'kairo-modules/r6.5-system').exists()
            results['source_patch']={'base':build['base_revision'],'files':len(source),'clean_index_apply':'passed','exact_snapshot_match':True,'old_module_tree_removed':True}
    out=json.dumps(results,indent=2)+'\n'
    if args.output: args.output.write_text(out,encoding='utf-8')
    print(out)

if __name__=='__main__':main()
