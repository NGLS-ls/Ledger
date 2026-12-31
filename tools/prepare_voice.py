"""Pin the Android speech runtime and four X-ASR assets outside the Git tree."""
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.request import urlopen
import shutil
import tarfile

ROOT = Path(__file__).resolve().parents[1] / 'app/android/.gradle/ledger-speech'
BASE = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/'
AAR = 'sherpa-onnx-static-link-onnxruntime-2.0.4.aar'
MODEL = 'sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-int8-2026-06-05'
ARCHIVE = '14919f03b74d9001fc8f2689c2ab1ea42c436db269e8c809144492f41612bfff'
RUNTIME = '0a8a733aeec4da28f0a22375606ee1c7d8b9c7125babd707a9a0d4e3a3975087'
ASSETS = {
    'encoder.int8.onnx': '7cbe8ee82e9124b30f7b4ca3df0d35b1e72ab7d45feed4143119b173e674de4e',
    'decoder.onnx': 'fd2ac10c5936a1411f7a68e669e8cfec882b17791dd2ca44ab9baf69bb8ab855',
    'joiner.int8.onnx': '82e88dad29301e29144565cd3b7347fa163f07ddb30ea60346b7c4c536adf4ba',
    'tokens.txt': 'ad0df596d9cc60c90795409549ccf7d1c4f901bdc060dd6b2b067d9ef2fddfaf',
}

def matches(path, digest):
    if not path.is_file():
        return False
    h = sha256()
    with path.open('rb') as data:
        for block in iter(lambda: data.read(1024 * 1024), b''):
            h.update(block)
    return h.hexdigest() == digest

def fetch(path, url, digest, offline):
    if offline:
        raise RuntimeError('Run python tools/prepare_voice.py online before building offline')
    with urlopen(BASE + url, timeout=120) as source, path.open('wb') as out:
        shutil.copyfileobj(source, out)
    if not matches(path, digest):
        raise ValueError('Wrong SHA-256 for ' + path.name)

def prepare(offline=False):
    assets = ROOT / 'assets/xasr'
    assets.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=ROOT) as tmp:
        scratch = Path(tmp)
        if not matches(ROOT / 'sherpa.aar', RUNTIME):
            file = scratch / AAR
            fetch(file, 'v2.0.4/' + AAR, RUNTIME, offline)
            file.replace(ROOT / 'sherpa.aar')
        if all(matches(assets / n, h) for n, h in ASSETS.items()):
            return
        packed = scratch / 'model.tar.bz2'
        fetch(packed, 'asr-models/' + MODEL + '.tar.bz2', ARCHIVE, offline)
        with tarfile.open(packed, 'r|bz2') as archive:
            for member in archive:
                name = member.name.removeprefix(MODEL + '/')
                if name not in ASSETS or not member.isfile():
                    continue
                with archive.extractfile(member) as src, (scratch / name).open('wb') as dst:
                    shutil.copyfileobj(src, dst)
        for name, h in ASSETS.items():
            file = scratch / name
            if not matches(file, h):
                raise ValueError('Bad speech model file: ' + name)
            file.replace(assets / name)

if __name__ == '__main__':
    import sys
    prepare('--offline' in sys.argv)
