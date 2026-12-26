// Instalador de SurrounDeadCoop: busca el juego, copia las partidas y pone UE4SS + el mod.
// Se compila con construir.py (C# 5, el compilador que trae Windows).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("Instalador de SurrounDeadCoop")]
[assembly: AssemblyProduct("SurrounDeadCoop")]
[assembly: AssemblyDescription("Mod cooperativo no oficial para SurrounDead")]
[assembly: AssemblyVersion("1.3.0.0")]

class Aviso : Exception { public Aviso(string t) : base(t) { } }

static class Juego
{
    public const string Exe = "SurrounDead-Win64-Shipping.exe";

    // Solo cuenta el juego de esa carpeta. Si Windows no deja ver cual es, se da por abierto.
    public static bool Abierto(string carpeta)
    {
        foreach (var p in Process.GetProcessesByName("SurrounDead-Win64-Shipping"))
            using (p)
                try
                {
                    var suya = Path.GetDirectoryName(p.MainModule.FileName);
                    if (string.Equals(Path.GetFullPath(suya), Path.GetFullPath(carpeta), StringComparison.OrdinalIgnoreCase)) return true;
                }
                catch (Exception) { return true; }
        return false;
    }

    // Acepta la carpeta del juego o cualquiera de las de dentro que llevan al ejecutable.
    public static string CarpetaDelExe(string carpeta)
    {
        if (string.IsNullOrEmpty(carpeta)) return null;
        foreach (var resto in new[] { "", @"Win64", @"Binaries\Win64", @"SurrounDead\Binaries\Win64" })
        {
            try
            {
                var c = Path.GetFullPath(Path.Combine(carpeta, resto));
                if (File.Exists(Path.Combine(c, Exe))) return c;
            }
            catch (ArgumentException) { }
            catch (NotSupportedException) { }
        }
        return null;
    }

    public static string Buscar()
    {
        var steam = new List<string>();
        steam.Add(Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath", null) as string);
        steam.Add(Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath", null) as string);
        foreach (var s in steam.Where(x => !string.IsNullOrEmpty(x)))
        {
            var bibliotecas = new List<string> { s };
            var lista = Path.Combine(s, @"steamapps\libraryfolders.vdf");
            if (File.Exists(lista))
                foreach (Match m in Regex.Matches(File.ReadAllText(lista), "\"path\"\\s+\"([^\"]+)\""))
                    bibliotecas.Add(m.Groups[1].Value.Replace(@"\\", @"\"));
            foreach (var b in bibliotecas)
            {
                var c = CarpetaDelExe(Path.Combine(b, @"steamapps\common\SurrounDead"));
                if (c != null) return c;
            }
        }
        return null;
    }
}

// Busca en GitHub la ultima version publicada del mod. Solo descarga los archivos de texto del
// mod (mod.zip); UE4SS y el propio instalador no cambian.
class Version
{
    public string Numero;
    public byte[] Zip; // null = la que trae el instalador
    public bool DeGitHub { get { return Zip != null; } }

    public static string Origen = "https://github.com/Vizpok/SurrounDeadCoop/releases/latest/download/";
    const int Maximo = 20 * 1024 * 1024;
    static readonly Regex Permitido = new Regex(@"^(Scripts/[A-Za-z0-9_]+\.lua|LEEME\.md|version\.txt)$");

    class Cliente : WebClient
    {
        protected override WebRequest GetWebRequest(Uri u)
        {
            var r = base.GetWebRequest(u);
            r.Timeout = 15000;
            var h = r as HttpWebRequest;
            if (h != null) { h.UserAgent = "SurrounDeadCoop-Instalador"; h.ReadWriteTimeout = 15000; }
            return r;
        }
    }

    static byte[] Bajar(string archivo)
    {
        ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072; // TLS 1.2
        using (var c = new Cliente())
        using (var s = c.OpenRead(new Uri(new Uri(Origen), archivo)))
        using (var m = new MemoryStream())
        {
            var b = new byte[65536]; int n;
            while ((n = s.Read(b, 0, b.Length)) > 0)
            {
                m.Write(b, 0, n);
                if (m.Length > Maximo) throw new InvalidDataException("El archivo es demasiado grande.");
            }
            return m.ToArray();
        }
    }

    public static System.Version Comparable(string t)
    {
        System.Version v;
        return t != null && System.Version.TryParse(t.Trim(), out v) ? v : new System.Version(0, 0);
    }

    public static Version Incluida()
    {
        byte[] t;
        Instalacion.Archivos("mod.zip").TryGetValue("version.txt", out t);
        return new Version { Numero = t == null ? "0.0" : Encoding.UTF8.GetString(t).Trim() };
    }

    // version.txt publicado: el numero en la primera linea y la huella SHA-256 de mod.zip en la segunda.
    static string[] Publicada()
    {
        var l = Encoding.UTF8.GetString(Bajar("version.txt")).Replace("\r", "").Split('\n');
        if (l.Length < 2 || !Regex.IsMatch(l[0].Trim(), @"^\d+(\.\d+){1,3}$") || !Regex.IsMatch(l[1].Trim(), "^[0-9a-fA-F]{64}$"))
            throw new InvalidDataException("La respuesta de GitHub no es la esperada.");
        return new[] { l[0].Trim(), l[1].Trim() };
    }

    public static string NumeroPublicado() { return Publicada()[0]; }

    // La mas nueva entre la publicada y la incluida. Lanza una excepcion si no hay conexion.
    public static Version Ultima()
    {
        var incluida = Incluida();
        var p = Publicada();
        if (Comparable(p[0]) <= Comparable(incluida.Numero)) return incluida;
        var zip = Bajar("mod.zip");
        using (var h = SHA256.Create())
            if (!BitConverter.ToString(h.ComputeHash(zip)).Replace("-", "").Equals(p[1], StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("La descarga ha llegado dañada.");
        using (var z = new ZipArchive(new MemoryStream(zip), ZipArchiveMode.Read))
            if (z.Entries.Any(e => !Permitido.IsMatch(e.FullName)) || z.GetEntry("Scripts/main.lua") == null || z.GetEntry("version.txt") == null)
                throw new InvalidDataException("La descarga no contiene lo que debería.");
        return new Version { Numero = p[0], Zip = zip };
    }
}

class Instalacion
{
    const string Mod = "SurrounDeadCoop";
    const string Cargador = "dwmapi.dll"; // lo que hace que el juego cargue UE4SS
    static readonly Regex Linea = new Regex(@"^[ \t]*SurrounDeadCoop[ \t]*:[^\r\n]*", RegexOptions.Multiline);
    static readonly Encoding Bytes = Encoding.GetEncoding(28591); // conserva cualquier byte

    readonly string win64, ue4ss, mods, carpetaMod, marca, listaMods;

    public Instalacion(string carpetaDelExe)
    {
        win64 = carpetaDelExe;
        ue4ss = Path.Combine(win64, "ue4ss");
        mods = Path.Combine(ue4ss, "Mods");
        carpetaMod = Path.Combine(mods, Mod);
        marca = Path.Combine(ue4ss, "instalado-por-SurrounDeadCoop.txt");
        listaMods = Path.Combine(mods, "mods.txt");
    }

    public bool Instalado { get { return File.Exists(Path.Combine(carpetaMod, @"Scripts\main.lua")); } }

    static ZipArchive Abrir(string recurso)
    {
        return new ZipArchive(Assembly.GetExecutingAssembly().GetManifestResourceStream(recurso), ZipArchiveMode.Read);
    }

    // La version puesta en el juego; null si no esta el mod.
    public string Puesta
    {
        get
        {
            var f = Path.Combine(carpetaMod, "version.txt");
            return !Instalado ? null : File.Exists(f) ? File.ReadAllText(f).Trim() : "1.0";
        }
    }

    static byte[] Leer(ZipArchiveEntry e)
    {
        using (var s = e.Open()) using (var m = new MemoryStream()) { s.CopyTo(m); return m.ToArray(); }
    }

    public static Dictionary<string, byte[]> Archivos(string recurso) { return Archivos(Abrir(recurso)); }

    static Dictionary<string, byte[]> Archivos(ZipArchive abierto)
    {
        var d = new Dictionary<string, byte[]>();
        using (var z = abierto)
            foreach (var e in z.Entries)
                if (!e.FullName.EndsWith("/")) d[e.FullName.Replace('/', '\\')] = Leer(e);
        return d;
    }

    static bool Igual(string ruta, byte[] datos)
    {
        if (!File.Exists(ruta) || new FileInfo(ruta).Length != datos.Length) return false;
        using (var h = SHA256.Create())
            return h.ComputeHash(File.ReadAllBytes(ruta)).SequenceEqual(h.ComputeHash(datos));
    }

    static void Escribir(string ruta, byte[] datos)
    {
        if (Igual(ruta, datos)) return;
        Directory.CreateDirectory(Path.GetDirectoryName(ruta));
        File.WriteAllBytes(ruta, datos);
    }

    static void Comprobar(string ruta, byte[] datos)
    {
        if (!Igual(ruta, datos))
            throw new Aviso("No ha quedado bien este archivo:\n" + ruta +
                "\n\nPuede que el antivirus lo haya apartado. Mira su historial antes de volver a intentarlo.");
    }

    void SinJuegoAbierto()
    {
        if (Juego.Abierto(win64)) throw new Aviso("SurrounDead está abierto. Ciérralo y vuelve a intentarlo.");
    }

    public string Instalar(Version version)
    {
        SinJuegoAbierto();
        var cargador = Archivos("ue4ss.zip");
        var mod = version.DeGitHub ? Archivos(new ZipArchive(new MemoryStream(version.Zip), ZipArchiveMode.Read)) : Archivos("mod.zip");
        if (Puesta != null && Version.Comparable(Puesta) > Version.Comparable(version.Numero))
            throw new Aviso("Ya tienes una versión más nueva (" + Puesta + "). Necesitas conexión a internet para comprobar si hay otra.");
        var dll = Path.Combine(ue4ss, "UE4SS.dll");
        var entrada = Path.Combine(win64, Cargador);

        if (File.Exists(Path.Combine(win64, "UE4SS.dll")))
            throw new Aviso("Este juego ya tiene otra versión de UE4SS, instalada de otra forma. No he cambiado nada, para no romper tus otros mods.");
        if (File.Exists(entrada) && !File.Exists(dll) && !Igual(entrada, cargador[Cargador]))
            throw new Aviso("Otro programa o mod ya usa el archivo dwmapi.dll en la carpeta del juego. No he cambiado nada, para no romperlo.");

        bool ajeno = File.Exists(dll) && !Igual(dll, cargador[@"ue4ss\UE4SS.dll"]);
        bool habia = File.Exists(dll) && File.Exists(entrada);

        // El mod primero y dwmapi.dll al final: si algo falla a medias, el juego abre sin mods.
        foreach (var a in mod)
        {
            var destino = Path.Combine(carpetaMod, a.Key);
            if (a.Key == @"Scripts\config.lua" && File.Exists(destino) && !Igual(destino, a.Value))
                File.Copy(destino, Path.Combine(carpetaMod, @"Scripts\config.anterior.lua"), true);
            Escribir(destino, a.Value);
        }
        if (!ajeno)
        {
            if (!habia) File.WriteAllText(marca, "UE4SS lo puso el instalador de SurrounDeadCoop\r\n");
            foreach (var a in cargador)
            {
                var destino = Path.Combine(win64, a.Key);
                if (a.Key != Cargador && !File.Exists(destino)) Escribir(destino, a.Value); // respeta ajustes
            }
        }
        Activar();
        if (!ajeno) Escribir(entrada, cargador[Cargador]);

        foreach (var a in mod) Comprobar(Path.Combine(carpetaMod, a.Key), a.Value);
        if (ajeno)
            return "Mod " + version.Numero + " instalado.\n\nYa tenías otra versión de UE4SS y la he respetado. El mod está probado con la 4.0.0: si no aparece el botón Multijugador, esa es la causa más probable.";
        Comprobar(dll, cargador[@"ue4ss\UE4SS.dll"]);
        Comprobar(entrada, cargador[Cargador]);
        return "Listo: versión " + version.Numero + ". Abre SurrounDead y pulsa Multijugador en el menú principal.";
    }

    void Activar()
    {
        var t = File.Exists(listaMods) ? Bytes.GetString(File.ReadAllBytes(listaMods)) : "";
        const string bom = "\u00EF\u00BB\u00BF"; // la marca UTF-8, leida byte a byte
        var nuevo = Linea.IsMatch(t) ? Linea.Replace(t, Mod + " : 1")
            : t.StartsWith(bom, StringComparison.Ordinal) ? bom + Mod + " : 1\r\n" + t.Substring(3)
            : Mod + " : 1\r\n" + t;
        if (nuevo != t) File.WriteAllText(listaMods, nuevo, Bytes);
    }

    public string Desinstalar()
    {
        SinJuegoAbierto();
        if (!Directory.Exists(carpetaMod) && !File.Exists(marca)) throw new Aviso("El mod no está instalado.");
        var cargador = Archivos("ue4ss.zip");
        var dll = Path.Combine(ue4ss, "UE4SS.dll");
        var proxy = Path.Combine(win64, Cargador);
        // Si despues se cambio por otra version, ya no es nuestro.
        bool nuestro = File.Exists(marca) && (!File.Exists(dll) || Igual(dll, cargador[@"ue4ss\UE4SS.dll"]))
            && (!File.Exists(proxy) || Igual(proxy, cargador[Cargador]));
        bool otrosMods = Directory.Exists(mods) && Directory.GetDirectories(mods).Any(d =>
            Path.GetFileName(d) != Mod && !cargador.Keys.Any(k =>
                k.StartsWith(@"ue4ss\Mods\" + Path.GetFileName(d) + @"\", StringComparison.OrdinalIgnoreCase)));

        if (nuestro && !otrosMods) File.Delete(proxy);
        if (Directory.Exists(carpetaMod)) Directory.Delete(carpetaMod, true);
        if (File.Exists(listaMods))
        {
            var t = Bytes.GetString(File.ReadAllBytes(listaMods));
            var nuevo = Regex.Replace(t, @"^[ \t]*SurrounDeadCoop[ \t]*:[^\r\n]*(\r?\n)?", "", RegexOptions.Multiline);
            if (nuevo != t) File.WriteAllText(listaMods, nuevo, Bytes);
        }
        if (!nuestro) return "Mod quitado. UE4SS sigue instalado, porque no es el que puso este instalador.";
        if (otrosMods) return "Mod quitado. UE4SS sigue instalado, porque lo usan otros mods.";

        foreach (var k in cargador.Keys.Where(k => k != Cargador)) File.Delete(Path.Combine(win64, k));
        File.Delete(Path.Combine(ue4ss, "UE4SS.log"));
        File.Delete(marca);
        BorrarVacias(ue4ss);
        return "Mod quitado. El juego queda como antes de instalarlo.";
    }

    static void BorrarVacias(string carpeta)
    {
        if (!Directory.Exists(carpeta)) return;
        foreach (var d in Directory.GetDirectories(carpeta)) BorrarVacias(d);
        if (!Directory.EnumerateFileSystemEntries(carpeta).Any()) Directory.Delete(carpeta);
    }

    // Devuelve la carpeta de la copia, o null si aun no hay partidas.
    public static string CopiarPartidas(string destino)
    {
        var origen = Path.Combine(Environment.GetEnvironmentVariable("LOCALAPPDATA") ?? "", @"SurrounDead\Saved\SaveGames");
        if (!Directory.Exists(origen)) return null;
        var copia = Path.Combine(destino, DateTime.Now.ToString("yyyy-MM-dd HH-mm-ss"));
        Directory.CreateDirectory(copia);
        foreach (var f in Directory.GetFiles(origen, "*", SearchOption.AllDirectories))
        {
            var a = Path.Combine(copia, f.Substring(origen.Length + 1));
            Directory.CreateDirectory(Path.GetDirectoryName(a));
            File.Copy(f, a, true);
        }
        return copia;
    }
}

class Ventana : Form
{
    readonly Label rotuloDonde, donde, estado;
    readonly Senal senal;
    readonly Placa instalar, quitar, elegir;
    string carpeta;

    public Ventana(string inicial)
    {
        Text = "SurrounDeadCoop";
        AutoScaleMode = AutoScaleMode.None;
        ClientSize = new Size(Aspecto.Px(520), Aspecto.Px(456));
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        Aspecto.Vestir(this);
        Font = Aspecto.Letra(10F);

        Poner(new Paisaje(), 0, 0, 520, 150);
        Poner(new Label { Text = "Mod cooperativo para SurrounDead", Font = Aspecto.Titular(21F) }, 20, 154, 480, 38);
        Poner(new Label { Text = "No oficial y en pruebas. Guarda una copia de tus partidas.", ForeColor = Aspecto.Gastada }, 22, 192, 476, 22);
        Poner(new Label { BackColor = Aspecto.Raya }, 24, 224, 472, 1);
        Poner(new Senal { Cual = "carpeta" }, 24, 240, 26, 26);
        rotuloDonde = Poner(new Label { ForeColor = Aspecto.Gastada }, 62, 234, 434, 20);
        donde = Poner(new Label { AutoEllipsis = true, UseMnemonic = false }, 62, 253, 434, 22);
        senal = Poner(new Senal(), 24, 286, 26, 26);
        estado = Poner(new Label { TextAlign = ContentAlignment.MiddleLeft }, 62, 284, 434, 30);
        instalar = Boton("Instalar", true, 22, 330, 476, 56, delegate { Instalar(); });
        elegir = Boton("Elegir carpeta...", false, 22, 400, 152, 38, delegate { Elegir(); });
        quitar = Boton("Quitar el mod", false, 184, 400, 152, 38, delegate { Quitar(); });
        Boton("Cerrar", false, 346, 400, 152, 38, delegate { Close(); });
        carpeta = inicial ?? Juego.Buscar();
        Refrescar();
        ActiveControl = instalar;
        BuscarNueva();
    }

    string publicada; // null mientras no se sepa

    // Sin bloquear la ventana. Sin internet no pasa nada: se instala la version incluida.
    void BuscarNueva()
    {
        Task.Factory.StartNew(() => Version.NumeroPublicado()).ContinueWith(t =>
        {
            if (t.Exception == null) publicada = t.Result;
            if (!IsDisposed) Refrescar();
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    T Poner<T>(T c, int x, int y, int an, int al) where T : Control
    {
        int px = Aspecto.Px(x), py = Aspecto.Px(y);
        c.SetBounds(px, py, Aspecto.Px(x + an) - px, Aspecto.Px(y + al) - py);
        Controls.Add(c);
        return c;
    }
    Placa Boton(string t, bool principal, int x, int y, int an, int al, EventHandler h) { var b = new Placa(principal) { Text = t }; b.Click += h; return Poner(b, x, y, an, al); }

    void Refrescar()
    {
        var puesta = carpeta != null ? new Instalacion(carpeta).Puesta : null;
        bool hay = carpeta != null, puesto = puesta != null;
        var ultima = Version.Incluida().Numero;
        if (Version.Comparable(publicada) > Version.Comparable(ultima)) ultima = publicada;
        bool nueva = puesto && Version.Comparable(ultima) > Version.Comparable(puesta);
        rotuloDonde.Text = hay ? "Juego encontrado en" : "No encuentro SurrounDead";
        donde.Text = hay ? Aspecto.RutaBonita(Path.GetFullPath(Path.Combine(carpeta, @"..\..\.."))) : "Pulsa «Elegir carpeta» y busca la del juego.";
        senal.Cual = !hay ? "" : !puesto || nueva ? "nueva" : "bien";
        estado.Text = !hay ? "" : !puesto ? "Todo listo para instalar la versión " + ultima + "."
            : nueva ? "Hay una versión nueva: " + ultima + ". Tienes la " + puesta + "."
            : publicada == null ? "Tienes la versión " + puesta + "." : "Tienes la última versión: " + puesta + ".";
        instalar.Text = !puesto ? "Instalar" : nueva ? "Actualizar" : "Volver a instalar";
        instalar.Enabled = hay;
        quitar.Enabled = puesto;
    }

    void Elegir()
    {
        using (var d = new FolderBrowserDialog { Description = "En Steam: clic derecho en SurrounDead, Administrar, Ver archivos locales. Elige esa carpeta." })
        {
            if (d.ShowDialog(this) != DialogResult.OK) return;
            var c = Juego.CarpetaDelExe(d.SelectedPath);
            if (c == null) { Decir("En esa carpeta no está SurrounDead.", true); return; }
            carpeta = c;
            Refrescar();
        }
    }

    void Instalar()
    {
        Hacer("/instalar", delegate
        {
            var nota = "";
            Version v;
            try { v = Version.Ultima(); }
            catch (Exception e)
            {
                v = Version.Incluida();
                nota = "\n\nNo he podido buscar una versión más nueva en internet, así que he usado la que trae este instalador.\n(" + e.Message + ")";
            }
            var copia = Instalacion.CopiarPartidas(Programa.CarpetaCopias());
            var t = new Instalacion(carpeta).Instalar(v) + nota;
            return copia == null ? t : t + "\n\nCopia de tus partidas:\n" + copia;
        });
    }

    void Quitar()
    {
        if (Cartel.Preguntar(this, "¿Quitar el mod de SurrounDead? Tus partidas no se tocan."))
            Hacer("/desinstalar", delegate { return new Instalacion(carpeta).Desinstalar(); });
    }

    void Hacer(string orden, Func<string> accion)
    {
        Cursor = Cursors.WaitCursor;
        instalar.Text = orden == "/instalar" ? "Instalando..." : "Quitando...";
        Update();
        try { Decir(accion()); }
        catch (Aviso e) { Decir(e.Message, true); }
        catch (UnauthorizedAccessException)
        {
            Decir("Windows pide permiso de administrador para escribir en la carpeta del juego. Te lo preguntará ahora.");
            try
            {
                var p = Process.Start(new ProcessStartInfo(Application.ExecutablePath,
                    orden + " /sincopia /mensaje /juego \"" + carpeta + "\"") { Verb = "runas", UseShellExecute = true });
                p.WaitForExit();
            }
            catch (System.ComponentModel.Win32Exception) { Decir("Sin ese permiso no se puede continuar.", true); }
        }
        catch (Exception e) { Decir("No se ha podido completar:\n" + e.Message, true); }
        finally { Cursor = Cursors.Default; Refrescar(); }
    }

    void Decir(string t, bool atencion = false) { Cartel.Decir(this, t, atencion); }
}

static class Programa
{
    public static string CarpetaCopias()
    {
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "SurrounDead - copias de partidas");
    }

    static string Valor(string[] a, string nombre)
    {
        int i = Array.IndexOf(a, nombre);
        return i >= 0 && i + 1 < a.Length ? a[i + 1] : null;
    }

    // Sin argumentos abre la ventana. Con /instalar o /desinstalar trabaja sin ella:
    //   /juego CARPETA  /copias CARPETA  /sincopia  /mensaje  /registro ARCHIVO
    //   /sinred (solo la version incluida)  /origen DIRECCION (para pruebas)
    [STAThread]
    static int Main(string[] a)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Version.Origen = Valor(a, "/origen") ?? Version.Origen;
        bool poner = a.Contains("/instalar"), quitar = a.Contains("/desinstalar");
        var dada = Valor(a, "/juego");
        var carpeta = dada != null ? Juego.CarpetaDelExe(dada) : null;
        if (!poner && !quitar) { Application.Run(new Ventana(carpeta)); return 0; }

        string texto; int codigo = 0;
        try
        {
            if (dada == null) carpeta = Juego.Buscar();
            if (carpeta == null) throw new Aviso("No encuentro SurrounDead.");
            if (poner && !a.Contains("/sincopia")) Instalacion.CopiarPartidas(Valor(a, "/copias") ?? CarpetaCopias());
            var i = new Instalacion(carpeta);
            if (!poner) texto = i.Desinstalar();
            else
            {
                Version v;
                try { v = a.Contains("/sinred") ? Version.Incluida() : Version.Ultima(); }
                catch (Exception) { v = Version.Incluida(); }
                texto = i.Instalar(v);
            }
        }
        catch (Aviso e) { texto = e.Message; codigo = 1; }
        catch (Exception e) { texto = "No se ha podido completar:\n" + e.Message; codigo = 2; }
        var registro = Valor(a, "/registro");
        if (registro != null) File.WriteAllText(registro, texto, Encoding.UTF8);
        if (a.Contains("/mensaje"))
            Cartel.Decir(null, texto, codigo != 0);
        return codigo;
    }
}
