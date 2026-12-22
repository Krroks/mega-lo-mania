"""Puente con chips.rs: ejecuta los reproductores de sonido originales y convierte en muestras lo que mandan a los chips.

Hacen falta rustc (la biblioteca se compila sola la primera vez y cuando cambia chips.rs) y ffmpeg.
"""
import ctypes as C
import subprocess
from pathlib import Path

import numpy as np

from comun import save_wav

SOURCE = Path(__file__).with_name("chips.rs")
DONE, TRAP = 0, 1
STOP = 0xFFFFF0                                     # dirección de retorno que nadie más usa


def library():
    path = SOURCE.parent / "__pycache__" / "chips.dll"
    if not path.exists() or path.stat().st_mtime < SOURCE.stat().st_mtime:
        path.parent.mkdir(exist_ok=True)
        subprocess.run(["rustc", "--edition", "2021", "-O", "-C", "panic=abort", "--crate-type", "cdylib", str(SOURCE),
                        "-o", str(path)], check=True)
    return C.CDLL(str(path))


LIB = library()


class State(C.Structure):
    _fields_ = [("r", C.c_uint32 * 16), ("seg", C.c_uint32 * 6),
                *((n, C.c_uint32) for n in "ip fl stop arg time nanos lo hi mode32 logged".split()),
                ("mem", C.c_void_p), ("size", C.c_uint32), ("cap", C.c_uint32), ("log", C.c_void_p), ("ports", C.c_void_p),
                ("bases", C.c_void_p)]


class Machine:
    """Procesador con su memoria. `log` son filas (microsegundo, 0x80000000 | puerto o dirección, byte)."""

    def __init__(self, kind, size, watch=(0, 0), nanos=1000, bases=None, capacity=4_000_000):
        self.run_ = getattr(LIB, kind + "_run")
        self.run_.argtypes = [C.c_void_p, C.c_uint64]
        self.memory, self.ports = np.zeros(size, np.uint8), np.zeros(65536, np.uint8)
        self.writes = np.zeros((capacity, 3), np.uint32)
        self.bases = bases
        self.s = State(size=size, cap=capacity, lo=watch[0], hi=watch[1], nanos=nanos, stop=STOP,
                       mode32=bases is not None, mem=self.memory.ctypes.data, log=self.writes.ctypes.data,
                       ports=self.ports.ctypes.data, bases=None if bases is None else bases.ctypes.data)

    def load(self, at, data):
        self.memory[at:at + len(data)] = np.frombuffer(bytes(data), np.uint8)

    def run(self, limit=50_000_000):
        return self.run_(C.byref(self.s), limit)

    def finish(self, limit=50_000_000):
        why = self.run(limit)
        assert why == DONE, f"parada {why} en {self.s.ip:#x}, dato {self.s.arg:#x}"

    @property
    def log(self):
        return self.writes[:self.s.logged].copy()


def register_writes(log, address, data):
    """(microsegundo, registro, valor) de un chip que se maneja escribiendo el registro en `address` y el valor en `data`."""
    assert (log[::2, 1] == address).all() and (log[1::2, 1] == data).all()
    times = np.maximum.accumulate(log[1::2, 0])     # una llamada larga puede pisar el principio de la siguiente
    return np.stack([times, log[::2, 2], log[1::2, 2]], 1)


def render(chip, log, seconds, rate, channels=1):
    """Muestras float32 de un chip a partir de filas (microsegundo, registro, valor)."""
    log = np.ascontiguousarray(log, np.uint32)
    assert (np.diff(log[:, 0].astype(np.int64)) >= 0).all(), "registro desordenado"
    out = np.zeros(round(seconds * rate) * channels, np.float32)
    f = getattr(LIB, chip)
    f.argtypes = [C.c_void_p, C.c_uint32, C.c_void_p, C.c_uint32, C.c_double]
    f.restype = None
    f(log.ctypes.data, len(log), out.ctypes.data, len(out) // channels, rate)
    return out.reshape(-1, channels) if channels > 1 else out


def ffmpeg(data, *source, rate=44100):
    """Muestras estéreo de lo que ffmpeg lee de `data` (bytes, o un fichero); `source` dice de qué formato es."""
    done = subprocess.run(["ffmpeg", "-v", "error", *source, "-i", str(data) if isinstance(data, Path) else "pipe:0", "-f", "f32le", "-ac", "2", "-ar", str(rate), "-"],
                          input=b"" if isinstance(data, Path) else bytes(data), capture_output=True, check=True)
    return np.frombuffer(done.stdout, np.float32).reshape(-1, 2)


def square(changes, seconds, rate):
    """Onda cuadrada de un altavoz: filas (segundo, frecuencia; 0 = callado). Cada muestra es la media de su intervalo."""
    edges = np.arange(round(seconds * rate) + 1) / rate
    times, pitch = np.array([(0, 0), *changes]).T
    phase = np.interp(edges, np.append(times, seconds + 1), np.cumsum(np.append(0, np.diff(np.append(times, seconds + 1)) * pitch)))
    area = np.abs((phase % 1) - 0.5) * -2                       # integral de la onda, en periodos
    now = pitch[np.searchsorted(times, edges[:-1], "right") - 1]
    return np.where(now > 0, np.diff(area) * rate / np.maximum(now, 1), 0).clip(-1, 1)


def one_pass(tick, voices, limit, least=1):
    """Llama a tick(n) hasta que cada voz haya vuelto a un estado ya visto, y al menos `least` veces.

    voices() da el estado de cada voz. Devuelve (tics, inicio y largo del bucle de la voz que más tarda en repetirse).
    """
    seen, found, n = {}, {}, 0
    while True:
        for i, state in enumerate(voices()):
            if i not in found and seen.setdefault((i, state), n) != n:
                found[i] = n, seen[i, state]
        if len(found) == i + 1:
            end, first = max(found.values())
            if n >= max(end, least):
                return n, first, end - first
        assert n < limit, "alguna voz ni acaba ni se repite"
        tick(n)
        n += 1


def finish_sound(samples, rate, loop, floor=1e-4):
    """Si lo que se repite, `loop` = (inicio, fin) en segundos, no suena, quita el silencio del final y el bucle."""
    level = np.abs(samples).reshape(len(samples), -1).max(1)
    if level[round(loop[0] * rate):].max(initial=0) > floor:
        return samples, [round(t, 3) for t in loop]
    heard = np.flatnonzero(level > floor)
    return samples[:heard[-1] + 1 if len(heard) else 0], None


def save_all(root, sounds, rate, level=0.9):
    """Guarda {nombre: (muestras, bucle)} con una misma ganancia, para que conserven el volumen que tienen entre sí.

    Devuelve (rutas, notas para el inventario); las piezas mudas no se guardan, solo se apuntan.
    """
    peak = max(np.abs(s).max(initial=0) for s, _ in sounds.values())
    paths = {name: root / f"{name}.wav" for name, (samples, _) in sounds.items() if len(samples)}
    for name, path in paths.items():
        save_wav(sounds[name][0] * (level / peak), rate, path)
    return list(paths.values()), {"rate": rate, "loops": {n: loop for n, (_, loop) in sounds.items() if loop},
                                  "silent": [n for n in sounds if n not in paths]}
