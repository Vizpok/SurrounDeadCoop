"""Crea el instalador y, a su lado, lo que se publica en GitHub (mod.zip y version.txt):
    py instalador/construir.py ZIP_OFICIAL_DE_UE4SS SALIDA.exe"""
import hashlib, os, pathlib, subprocess, sys, tempfile, zipfile

HUELLA = "251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45"  # v4.0.0, publicada en GitHub
aqui = pathlib.Path(__file__).resolve().parent
ue4ss, salida = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2]).resolve()
if hashlib.sha256(ue4ss.read_bytes()).hexdigest() != HUELLA:
    sys.exit("El zip de UE4SS no es el oficial 4.0.0")

with tempfile.TemporaryDirectory() as tmp:
    mod = pathlib.Path(tmp, "mod.zip")
    raiz = aqui.parent / "SurrounDeadCoop"
    with zipfile.ZipFile(mod, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(raiz.rglob("*")):
            # Nada personal: el ultimo codigo usado se queda fuera.
            if f.is_file() and (f.suffix in (".lua", ".md") or f.name == "version.txt"):
                z.write(f, f.relative_to(raiz).as_posix())
    datos = mod.read_bytes()
    (salida.parent / "mod.zip").write_bytes(datos)
    numero = (raiz / "version.txt").read_text().strip()
    (salida.parent / "version.txt").write_text(f"{numero}\n{hashlib.sha256(datos).hexdigest()}\n", newline="\n")
    csc = pathlib.Path(os.environ["WINDIR"], r"Microsoft.NET\Framework64\v4.0.30319\csc.exe")
    r = subprocess.run([str(csc), "/nologo", "/target:winexe", "/platform:anycpu", "/optimize+", "/codepage:65001",
        "/warnaserror+", f"/out:{salida}", f"/win32manifest:{aqui / 'app.manifest'}",
        f"/win32icon:{aqui / 'icono.ico'}",
        f"/resource:{ue4ss},ue4ss.zip", f"/resource:{mod},mod.zip",
        "/r:System.Windows.Forms.dll", "/r:System.Drawing.dll", "/r:System.IO.Compression.dll",
        str(aqui / "Instalador.cs"), str(aqui / "Aspecto.cs")], capture_output=True, text=True, errors="replace")
    print(r.stdout, r.stderr)
    if r.returncode: sys.exit(1)
print(salida.name, salida.stat().st_size, hashlib.sha256(salida.read_bytes()).hexdigest())
