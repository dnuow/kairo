"""Capture six real KAIRO scenes in a fresh, isolated Linux/EGL configuration."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
from native_mpv import NativeMPV

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--source', required=True, type=Path, help='KAIRO source checkout')
parser.add_argument('--assets', required=True, type=Path, help='Complete KAIRO config containing fonts and icon banks')
parser.add_argument('--media', required=True, type=Path, help='Official Big Buck Bunny Sunflower MP4')
parser.add_argument('--libmpv', required=True, help='Path to libmpv.so.2')
parser.add_argument('--workdir', required=True, type=Path, help='New directory for isolated state and captures')
args = parser.parse_args()
source, assets, media = (p.resolve() for p in (args.source, args.assets, args.media))
work = args.workdir.resolve()
work.mkdir(parents=True, exist_ok=False)
config, output, library = work/'config', work/'screenshots', work/'demo-library'
for folder in (config, output, library, config/'kairo-modules', config/'kairo-cache'):
    folder.mkdir(parents=True, exist_ok=True)
script_dir = Path(__file__).resolve().parent
for destination, target in (
    (config/'kairo-modules/system', source/'kairo-modules/system'),
    (config/'fonts', assets/'fonts'),
    (config/'kairo-modules/r5.9-navigation', assets/'kairo-modules/r5.9-navigation'),
    (config/'kairo-modules/r6.2.3-universal-metal', assets/'kairo-modules/r6.2.3-universal-metal'),
    (config/'kairo-shaders', source/'config/kairo-shaders'),
):
    if not target.exists():
        raise FileNotFoundError(target)
    destination.symlink_to(target, target_is_directory=True)
shutil.copyfile(script_dir/'preferences.json', config/'kairo-preferences.json')
movie = library/'Big Buck Bunny (2008).mp4'
movie.symlink_to(media)
os.environ.update(KAIRO_CAPTURE_SOURCE=str(source), KAIRO_CAPTURE_LIBRARY=str(library), KAIRO_CAPTURE_META=str(output))
player = NativeMPV(args.libmpv, config, script_dir/'capture_driver.lua', renderer='gl', log=output/'mpv.log')
records = []
try:
    player.command('loadfile', str(movie))
    player.pump(2)
    player.command('seek', '90', 'absolute+exact')
    player.pump(1)
    for name in ('playback', 'home', 'library', 'profiles', 'equalizer', 'settings'):
        if name == 'home':
            player.command('stop')
            player.pump(.3)
        player.command('script-message', 'capture-scene', name)
        player.pump(3.5)
        player.command('script-message', 'capture-refresh-metadata', name)
        player.pump(.2)
        record = player.save(output/(name+'.png'))
        record['scene'] = name
        record['app'] = json.loads((output/(name+'-app.json')).read_text())
        records.append(record)
        print(name, flush=True)
finally:
    player.close()
manifest = {
    'size': [1280, 720], 'scenes': records, 'commands': player.commands,
    'logs': player.logs, 'egl_version': player.egl.version, 'gl_version': player.egl.gl_version,
    'capture_only_options': {'gpu-sw': 'yes', 'gpu-dumb-mode': 'yes', 'gpu-shader-cache': 'no', 'hwdec': 'no'},
    'media_file': str(media), 'media_sha256': hashlib.sha256(media.read_bytes()).hexdigest(),
}
(output/'capture-manifest.json').write_text(json.dumps(manifest, indent=2, ensure_ascii=False)+'\n')
print('Saved native captures to', output)
