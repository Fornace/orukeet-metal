"""Assemble the orukeet release tree and its release.json (BLAKE3 per file, for the fornace-models installer).

usage: python3 -I tools/stage.py STAGE_DIR --store orukeet-YYYYMMDD --commit SHA \
           --orukeet-repo DIR --itn DIR --model ASR.gguf --model DIAR.gguf --model VAD.gguf \
           --license NAME=PATH ...
Copies build/dist (libraries under their install names: R2 has no symlinks), the models,
ITN grammars for the Orukeet languages it covers, and the licences.
"""
import argparse, json, os, shutil, subprocess, sys
from pathlib import Path

PUBLIC = 'https://pub-06296f388be24ad49bd4b3555598523b.r2.dev'
ITN_LANGS = ('en', 'es', 'fr', 'de')  # Orukeet languages with NeMo-Speech.cpp ITN grammars

def clone(src: Path, dst: Path):
    dst.parent.mkdir(parents=True, exist_ok=True)
    if dst.exists():
        dst.unlink()
    subprocess.run(['cp', '-c', str(src), str(dst)], check=True)  # APFS clone, no extra bytes

def install_name(lib: Path) -> str:
    out = subprocess.run(['otool', '-D', str(lib)], check=True, capture_output=True, text=True).stdout
    return out.strip().splitlines()[-1].removeprefix('@rpath/')

def blake3(path: Path) -> str:
    out = subprocess.run(['b3sum', '--no-names', str(path)], check=True, capture_output=True, text=True).stdout
    return 'blake3:' + out.strip()

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('stage', type=Path)
    ap.add_argument('--dist', type=Path, default=Path(__file__).resolve().parents[1] / 'build/dist')
    ap.add_argument('--store', required=True)
    ap.add_argument('--commit', required=True)
    ap.add_argument('--itn', type=Path, required=True)
    ap.add_argument('--model', type=Path, action='append', required=True)
    ap.add_argument('--license', action='append', default=[])
    ap.add_argument('--info', type=Path, help='JSON merged into release.json (provenance, measurements)')
    a = ap.parse_args()
    st, dist = a.stage, a.dist
    if st.exists():
        shutil.rmtree(st)
    for exe in ('nemo-speech', 'orukeet'):
        clone(dist / 'bin' / exe, st / 'bin' / exe)
    for lib in sorted((dist / 'lib').glob('*.dylib')):
        if not lib.is_symlink():
            clone(lib, st / 'lib' / install_name(lib))
    for h in sorted((dist / 'include/nemo_speech').glob('*.h')):
        clone(h, st / 'include/nemo_speech' / h.name)
    for f in sorted((dist / 'share/nemo-speech').rglob('*')):
        if f.is_file():
            clone(f, st / 'share/nemo-speech' / f.relative_to(dist / 'share/nemo-speech'))
    for f in sorted((dist / 'share/licenses/nemo-speech').rglob('*')):
        if f.is_file():
            clone(f, st / 'licenses/nemo-speech' / f.relative_to(dist / 'share/licenses/nemo-speech'))
    for lang in ITN_LANGS:
        for f in sorted((a.itn / lang).rglob('*')):
            if f.is_file():
                clone(f, st / 'share/orukeet/itn' / lang / f.relative_to(a.itn / lang))
    for m in a.model:
        clone(m.resolve(), st / 'models' / m.name)
    for spec in a.license:
        name, path = spec.split('=', 1)
        clone(Path(path), st / 'licenses' / name)

    files = []
    for f in sorted(p for p in st.rglob('*') if p.is_file()):
        rel = f.relative_to(st).as_posix()
        files.append({'path': rel, 'bytes': f.stat().st_size, 'blake3': blake3(f),
                      'executable': os.access(f, os.X_OK) and rel.startswith('bin/'),
                      'url': f'{PUBLIC}/{a.store}/{rel}'})
    release = {'product': 'orukeet', 'store': a.store,
               'repository': 'matchbox::github/Fornace/orukeet-metal', 'commit': a.commit}
    if a.info:
        release.update(json.loads(a.info.read_text()))
    release['files'] = files
    (st / 'release.json').write_text(json.dumps(release, indent=2, ensure_ascii=False) + '\n')
    total = sum(f['bytes'] for f in files)
    print(f'staged {len(files)} files, {total / 1e6:.1f} MB in {st}')

if __name__ == '__main__':
    sys.exit(main())
