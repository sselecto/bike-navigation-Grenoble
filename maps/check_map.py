"""Vérifie le format et la cohérence des trois copies de la carte."""
from collections import Counter
from hashlib import sha256
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
data = (ROOT / "maps/map.bin").read_bytes()
assert data == (ROOT / "app/assets/map.bin").read_bytes(), "Copies différentes"
header_hash = sha256()
with (ROOT / "firmware/src/map_data.h").open() as header:
    for line in header:
        if line.startswith("0x"):
            header_hash.update(bytes.fromhex(line.replace("0x", "").replace(",", "")))
assert header_hash.digest() == sha256(data).digest(), "Carte du firmware différente"

offset = 4
polygons, = struct.unpack_from("<I", data)
for _ in range(polygons):
    cls, _, _, _, count = struct.unpack_from("<BhhHH", data, offset)
    assert cls in (0, 1)
    offset += 9 + count * 12
    assert offset <= len(data), "Polygone incomplet"
ways, = struct.unpack_from("<I", data, offset)
offset += 4
classes = Counter()
for _ in range(ways):
    cls, _, _, _, count = struct.unpack_from("<BhhHH", data, offset)
    assert cls & 0x7f <= 10 and count >= 2
    classes[cls & 0x7f] += 1
    offset += 9 + count * 4
    assert offset <= len(data), "Voie incomplète"
assert offset == len(data), "Octets supplémentaires"
print(f"Carte OK : {len(data)} octets, {polygons} surfaces, {ways} voies")
print(f"Classes de voies : {dict(sorted(classes.items()))}")
