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
    gh_name=f'KAIRO-{version}-GitHub-Update.zip'
    patch_path=args.directory/'KAIRO-Patch.tar.gz'
    with zipfile.ZipFile(args.directory/gh_name) as gh:
        assert gh.testzip() is None
        names=gh.namelist()
        assert len(set(names))==len(names)
        checked=set()
        for line in gh.read('MANIFEST.sha256').decode('utf-8').splitlines():
            digest,rel=line.split('  ',1)
            assert not rel.startswith('/') and '..' not in Path(rel).parts
            assert rel not in checked
            assert hashlib.sha256(gh.read(rel)).hexdigest()==digest,rel
            checked.add(rel)
        assert checked==set(names)-{'MANIFEST.sha256'}
        results['archives'][gh_name]={'files':len(names),'hashes_verified':len(checked),'crc':'passed'}

        source={n[len('source/'):]:gh.read(n) for n in names if n.startswith('source/')}
        identity=gh.read('release-assets/build-info.json')
        metadata=json.loads(identity)
        assert metadata['schema']==1 and metadata['version']==version
        assert metadata['revision']==build['source_revision']
        assert metadata['modified']==build['dirty_qa_build']
        assert gh.read('release-assets/KAIRO-Patch.tar.gz')==patch_path.read_bytes()
        with tarfile.open(patch_path) as patch:
            marker='kairo-modules/r6.5-system/.kairo-system-bridge'
            payload=set()
            for member in patch.getmembers():
                name=member.name
                assert member.isfile() and '..' not in Path(name).parts,name
                assert name=='scripts/kairo.lua' or name.startswith('kairo-modules/r6.5-system/'),name
                assert name not in payload
                payload.add(name)
                packed=patch.extractfile(member).read()
                if name==marker:
                    assert packed==(version+'\n').encode()
                    continue
                rel=name.replace('kairo-modules/r6.5-system/','kairo-modules/system/',1)
                if rel=='kairo-modules/system/build-info.json':
                    assert packed==identity, 'Sync build identity differs from the release record'
                    continue
                assert packed==source[rel],('Sync payload differs from source',rel)
                if rel=='kairo-modules/system/assets/kairo-jams-peer':
                    assert member.mode & 0o111, 'Linux Jams peer must be executable after Sync'
            assert marker in payload
            assert len(payload)==build['application_files']+1
            results['bridge']={'files':len(payload),'exact_source_payload':True,'single_tree':True}
        if not args.snapshot_only:
            for rel,data in source.items():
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
