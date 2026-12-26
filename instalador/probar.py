"""Prueba el instalador con carpetas falsas:  py instalador/probar.py INSTALADOR.exe ZIP_OFICIAL_DE_UE4SS"""
import hashlib, io, os, pathlib, shutil, subprocess, sys, tempfile, zipfile
from concurrent.futures import ThreadPoolExecutor

exe, oficial = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve()
MOD = pathlib.Path(__file__).resolve().parent.parent / "SurrounDeadCoop"
base = pathlib.Path(tempfile.mkdtemp(prefix="coop ñ "))

def foto(d): return {f.relative_to(d).as_posix(): f.read_bytes() if f.is_file() else None for f in d.rglob("*")}

class Juego:
    def __init__(s, nombre):
        s.raiz = base / nombre; s.w = s.raiz / "juego/SurrounDead/Binaries/Win64"; s.w.mkdir(parents=True)
        (s.w / "SurrounDead-Win64-Shipping.exe").write_bytes(b"x"); (s.w / "tbb12.dll").write_bytes(b"y")
        s.g = s.raiz / "local/SurrounDead/Saved/SaveGames"; s.g.mkdir(parents=True); (s.g / "a.sav").write_bytes(b"partida")
        s.mods = s.w / "ue4ss/Mods"; s.coop = s.mods / "SurrounDeadCoop"
    def oficial(s):
        with zipfile.ZipFile(oficial) as z: z.extractall(s.w)
    def __call__(s, orden, carpeta=None, origen=None):
        reg = s.raiz / "registro.txt"
        r = subprocess.run([str(exe), orden, "/juego", str(carpeta or s.raiz / "juego"), "/copias", str(s.raiz / "copias"),
            "/registro", str(reg)] + (["/origen", origen.as_uri() + "/"] if origen else ["/sinred"]), env={**os.environ, "LOCALAPPDATA": str(s.raiz / "local")}, timeout=50)
        s.texto = reg.read_text("utf-8-sig"); return r.returncode
    def lista(s): return (s.mods / "mods.txt").read_bytes()

def limpio(c):
    j = Juego("limpio"); antes = foto(j.w)
    c("instala", j("/instalar") == 0 and "Listo" in j.texto)
    r = Juego("referencia"); r.oficial(); shutil.copytree(MOD, r.coop, ignore=shutil.ignore_patterns("*.txt"))
    (r.mods / "mods.txt").write_bytes(b"SurrounDeadCoop : 1\r\n" + r.lista())
    f = foto(j.w); f.pop("ue4ss/instalado-por-SurrounDeadCoop.txt"); f.pop("ue4ss/Mods/SurrounDeadCoop/version.txt"); c("queda igual que la instalacion probada en el juego", f == foto(r.w))
    copias = list((j.raiz / "copias").rglob("a.sav")); c("copia las partidas", len(copias) == 1 and copias[0].read_bytes() == b"partida")
    (j.coop / "ultimo_codigo.txt").write_text("1"); (j.w / "ue4ss/UE4SS.log").write_text("l"); (j.w / "ue4ss/UE4SS-settings.ini").write_text("mio")
    cfg = j.coop / "Scripts/config.lua"; cfg.write_text("viejo"); (j.coop / "Scripts/main.lua").write_text("viejo")
    c("actualiza", j("/instalar") == 0 and (j.coop / "Scripts/main.lua").read_bytes() == (MOD / "Scripts/main.lua").read_bytes())
    c("al actualizar guarda ajustes y codigo", (j.coop / "Scripts/config.anterior.lua").read_text() == "viejo"
      and (j.coop / "ultimo_codigo.txt").exists() and (j.w / "ue4ss/UE4SS-settings.ini").read_text() == "mio")
    c("una sola linea en mods.txt", j.lista().count(b"SurrounDeadCoop") == 1)
    c("quitar deja el juego como estaba", j("/desinstalar") == 0 and foto(j.w) == antes)
    c("quitar no toca las partidas", (j.g / "a.sav").read_bytes() == b"partida"); c("quitar dos veces avisa", j("/desinstalar") == 1)

def otros_mods(c):
    j = Juego("otros"); j("/instalar"); (j.mods / "Ajeno").mkdir(); (j.mods / "Ajeno/a.lua").write_text("a")
    c("con otros mods, UE4SS se queda", j("/desinstalar") == 0 and (j.w / "dwmapi.dll").exists() and (j.mods / "Ajeno/a.lua").exists()
      and not j.coop.exists() and b"SurrounDeadCoop" not in j.lista())

def ya_tenia(c):
    j = Juego("tenia"); j.oficial(); antes = foto(j.w)
    c("con UE4SS 4.0.0 propio, instala", j("/instalar") == 0 and j.coop.exists())
    c("y al quitar lo deja intacto", j("/desinstalar") == 0 and foto(j.w) == antes)

def otra_version(c):
    j = Juego("version"); j.oficial(); (j.w / "ue4ss/UE4SS.dll").write_bytes(b"5"); (j.w / "dwmapi.dll").write_bytes(b"5")
    c("respeta otra version y avisa", j("/instalar") == 0 and "otra versión" in j.texto and (j.w / "dwmapi.dll").read_bytes() == b"5"
      and (j.w / "ue4ss/UE4SS.dll").read_bytes() == b"5" and j.coop.exists())
    k = Juego("cambiada"); k("/instalar"); (k.w / "ue4ss/UE4SS.dll").write_bytes(b"5"); k("/desinstalar")
    c("si luego se cambio de version, no la borra", (k.w / "ue4ss/UE4SS.dll").exists() and (k.w / "dwmapi.dll").exists() and not k.coop.exists())

def bloqueos(c):
    for n, archivo in (("dwmapi de otro programa", "dwmapi.dll"), ("UE4SS antiguo", "UE4SS.dll")):
        j = Juego(archivo); (j.w / archivo).write_bytes(b"otro"); antes = foto(j.w)
        c(n + ": no cambia nada", j("/instalar") == 1 and foto(j.w) == antes)
    j = Juego("mala"); c("carpeta equivocada: avisa", j("/instalar", j.g) == 1 and "No encuentro" in j.texto)
    c("acepta la carpeta de dentro", j("/instalar", j.w) == 0)

def lineas(c):
    j = Juego("lineas"); j.oficial(); (j.mods / "mods.txt").write_bytes(b"A : 1\r\n SurrounDeadCoop : 0\r\nB : 1\r\n"); j("/instalar")
    c("reactiva el mod si estaba apagado", j.lista() == b"A : 1\r\nSurrounDeadCoop : 1\r\nB : 1\r\n")
    (j.mods / "mods.txt").write_bytes(b"\xef\xbb\xbfA\xc3\xb1 : 1\n"); j("/instalar")
    c("respeta la codificacion de mods.txt", j.lista() == b"\xef\xbb\xbfSurrounDeadCoop : 1\r\nA\xc3\xb1 : 1\n")

def publicar(nombre, numero, archivos, huella=None):
    d = base / nombre; d.mkdir(); b = io.BytesIO()
    with zipfile.ZipFile(b, "w") as z:
        for k, v in archivos.items(): z.writestr(k, v)
    (d / "mod.zip").write_bytes(b.getvalue()); (d / "version.txt").write_text(f"{numero}\n{huella or hashlib.sha256(b.getvalue()).hexdigest()}\n"); return d

def actualizar(c):
    j = Juego("nube"); v = lambda: (j.coop / "version.txt").read_text().strip(); main = lambda: (j.coop / "Scripts/main.lua").read_bytes()
    incluida = (MOD / "version.txt").read_text().strip(); bueno = {"Scripts/main.lua": "nuevo", "version.txt": "9.0.0"}
    c("sin conexion instala la incluida", j("/instalar", origen=base / "noexiste") == 0 and v() == incluida)
    j("/instalar", origen=publicar("danada", "9.0.0", bueno, "0" * 64)); c("descarga danada: no se usa", v() == incluida)
    j("/instalar", origen=publicar("fuera", "9.0.0", {**bueno, "../../fuera.dll": "x"})); c("descarga con archivos de mas: no se usa", v() == incluida)
    j("/instalar", origen=publicar("vieja", "0.1", {**bueno, "version.txt": "0.1"})); c("version vieja: se queda la incluida", v() == incluida)
    c("version nueva: se descarga y se instala", j("/instalar", origen=publicar("nueva", "9.0.0", bueno)) == 0 and v() == "9.0.0" and main() == b"nuevo" and "9.0.0" in j.texto)
    c("no se vuelve atras sin querer", j("/instalar") == 1 and v() == "9.0.0" and main() == b"nuevo")

def correr(p):
    r = []
    try: p(lambda n, ok: r.append((n, bool(ok))))
    except Exception as e: r.append((f"{p.__name__}: {e!r}", False))
    return r

try:
    with ThreadPoolExecutor(3) as ex: res = sum(ex.map(correr, [limpio, otros_mods, ya_tenia, otra_version, bloqueos, lineas, actualizar]), [])
finally: shutil.rmtree(base, ignore_errors=True)
for n, ok in res: print("ok   " if ok else "FALLO", n)
malos = sum(not ok for _, ok in res); print(len(res), "comprobaciones,", malos, "fallos"); sys.exit(malos)
