// El aspecto de la ventana: colores, paisaje, botones y mensajes. Aqui no hay nada que instale.
// Todo se dibuja con codigo, sin imagenes del juego, y se adapta al tamaño de letra de Windows.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

static class Aspecto
{
    // Una caja de suministros: chapa verde oliva, letras pintadas y el ocre de la hierba del juego.
    public static readonly Color Chapa = Color.FromArgb(52, 56, 40), ChapaClara = Color.FromArgb(70, 75, 54),
        ChapaOscura = Color.FromArgb(37, 40, 29), Raya = Color.FromArgb(86, 91, 66),
        Pintura = Color.FromArgb(236, 229, 206), Gastada = Color.FromArgb(178, 174, 148),
        Ocre = Color.FromArgb(214, 164, 62), Tinta = Color.FromArgb(38, 31, 14), Oxido = Color.FromArgb(222, 128, 78);

    static readonly string Rotulo = Hay("Bahnschrift SemiBold Condensed", "Bahnschrift SemiCondensed", "Segoe UI Semibold");
    static readonly string Normal = Hay("Bahnschrift", "Segoe UI");

    static string Hay(params string[] nombres)
    {
        using (var f = new InstalledFontCollection())
            return nombres.FirstOrDefault(n => f.Families.Any(x => x.Name == n)) ?? FontFamily.GenericSansSerif.Name;
    }

    // Las medidas del codigo son para pantallas al 100 %. Se agrandan aqui y no con AutoScaleMode,
    // que en Windows Forms agranda dos veces los textos.
    static readonly float Escala = MirarEscala();
    static float MirarEscala() { using (var g = Graphics.FromHwnd(IntPtr.Zero)) return g.DpiX / 96f; }
    public static int Px(float n) { return (int)Math.Round(n * Escala); }

    public static Font Letra(float puntos) { return new Font(Normal, puntos); }
    public static Font Titular(float puntos) { return new Font(Rotulo, puntos); }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr ventana, int cual, ref int valor, int tam);

    // La barra de arriba, del color de la chapa. En Windows 10 se queda en oscuro o como estaba.
    public static void Vestir(Form f)
    {
        f.BackColor = Chapa;
        f.ForeColor = Pintura;
        f.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        f.HandleCreated += delegate
        {
            int si = 1, fondo = ColorTranslator.ToWin32(ChapaOscura), texto = ColorTranslator.ToWin32(Pintura);
            try
            {
                DwmSetWindowAttribute(f.Handle, 20, ref si, 4);
                DwmSetWindowAttribute(f.Handle, 35, ref fondo, 4);
                DwmSetWindowAttribute(f.Handle, 36, ref texto, 4);
            }
            catch (DllNotFoundException) { }
        };
    }

    // "c:\program files" -> "C:\Program Files", como se llaman de verdad las carpetas.
    public static string RutaBonita(string ruta)
    {
        try
        {
            var d = new DirectoryInfo(ruta);
            if (d.Parent == null) return d.Name.ToUpperInvariant();
            return Path.Combine(RutaBonita(d.Parent.FullName), d.Parent.GetDirectories(d.Name)[0].Name);
        }
        catch (Exception) { return ruta; }
    }

    public static Color Mezcla(Color a, Color b, double t)
    {
        t = Math.Max(0, Math.Min(1, t));
        return Color.FromArgb((int)(a.R + (b.R - a.R) * t), (int)(a.G + (b.G - a.G) * t), (int)(a.B + (b.B - a.B) * t));
    }

    public static void Poligono(Graphics g, Color c, params float[] xy)
    {
        var p = new PointF[xy.Length / 2];
        for (int i = 0; i < p.Length; i++) p[i] = new PointF(xy[2 * i], xy[2 * i + 1]);
        using (var b = new SolidBrush(c)) g.FillPolygon(b, p);
    }

    // Con el borde del mismo color, para que no se vea la junta con la faceta de al lado.
    public static void Faceta(Graphics g, Color c, float ax, float ay, float bx, float by, float cx, float cy)
    {
        Poligono(g, c, ax, ay, bx, by, cx, cy);
        using (var p = new Pen(c, 0.7f) { LineJoin = LineJoin.Round })
            g.DrawPolygon(p, new[] { new PointF(ax, ay), new PointF(bx, by), new PointF(cx, cy) });
    }
}

// El claro del bosque al atardecer, con el grupo rodeado. Siempre sale el mismo: la semilla es fija.
class Paisaje : Control
{
    Bitmap hecho;

    public Paisaje() { SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true); TabStop = false; }

    protected override void Dispose(bool d) { if (d && hecho != null) hecho.Dispose(); base.Dispose(d); }

    protected override void OnPaint(PaintEventArgs e)
    {
        if (Width < 1 || Height < 1) return;
        if (hecho == null || hecho.Size != Size)
        {
            if (hecho != null) hecho.Dispose();
            hecho = new Bitmap(Width, Height);
            using (var g = Graphics.FromImage(hecho))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.ScaleTransform(Width / 520f, Height / 150f);
                Dibujar(g);
            }
        }
        e.Graphics.DrawImageUnscaled(hecho, 0, 0);
    }

    static readonly Color Alto = Color.FromArgb(84, 108, 128), Bajo = Color.FromArgb(222, 190, 134),
        Bruma = Color.FromArgb(158, 156, 126), Bosque = Color.FromArgb(44, 56, 44),
        Hierba = Color.FromArgb(150, 128, 58), HierbaSombra = Color.FromArgb(78, 78, 42);
    const float SolX = 372, SolY = 74;

    static void Dibujar(Graphics g)
    {
        var r = new Random(1645820);
        // Cielo por facetas, como los modelos del juego: mas claro cuanto mas cerca del sol.
        const int col = 14, fil = 5;
        var px = new float[col + 1, fil + 1]; var py = new float[col + 1, fil + 1];
        for (int i = 0; i <= col; i++)
            for (int j = 0; j <= fil; j++)
            {
                px[i, j] = i * 520f / col + (i > 0 && i < col ? r.Next(-12, 13) : 0);
                py[i, j] = j * 100f / fil + (j > 0 && j < fil ? r.Next(-6, 7) : 0);
            }
        for (int i = 0; i < col; i++)
            for (int j = 0; j < fil; j++)
            {
                Cielo(g, r, px[i, j], py[i, j], px[i + 1, j], py[i + 1, j], px[i, j + 1], py[i, j + 1]);
                Cielo(g, r, px[i + 1, j], py[i + 1, j], px[i + 1, j + 1], py[i + 1, j + 1], px[i, j + 1], py[i, j + 1]);
            }
        using (var b = new SolidBrush(Color.FromArgb(250, 226, 172))) g.FillEllipse(b, SolX - 13, SolY - 13, 26, 26);

        // Tres filas de pinos; las de atras se pierden en la bruma.
        for (int capa = 0; capa < 3; capa++)
            for (float x = -8 + capa * 5; x < 530; x += 9 + capa * 5 + r.Next(0, 9 + capa * 6))
            {
                float claro = Math.Abs(x - SolX) < 34 + capa * 34 ? 0.45f : 1;
                Pino(g, r, x, 98 + capa * 5, (26 + capa * 12 + r.Next(0, 14 + capa * 6)) * claro, Aspecto.Mezcla(Bruma, Bosque, 0.3 + capa * 0.33));
            }

        Suelo(g, r);
        // Los que se acercan, entre los arboles y la hierba.
        foreach (var x in new[] { 128f, 176f, 214f, 262f, 441f, 472f }) Muerto(g, x, 115 + (x % 7), 1.15f + (x % 5) * 0.09f, x < SolX ? 1 : -1);
        // El grupo, espalda con espalda.
        Vivo(g, 343, 129, 1.75f, -1, true);
        Vivo(g, 392, 129, 1.7f, 1, false);
        Vivo(g, 367, 132, 1.85f, 1, true);
        for (int i = 0; i < 330; i++) Brizna(g, r, r.Next(-4, 524), 125 + r.Next(0, 19));

        // Pinos grandes a los lados, que enmarcan la escena.
        Pino(g, r, 22, 152, 132, Color.FromArgb(34, 42, 32));
        Pino(g, r, 74, 150, 88, Color.FromArgb(40, 48, 36));
        Pino(g, r, 505, 152, 118, Color.FromArgb(34, 42, 32));
        // El borde del terreno es ya la chapa de la ventana.
        Aspecto.Poligono(g, Aspecto.Chapa, 0, 150, 0, 139, 48, 143, 96, 138, 150, 144, 214, 140, 262, 145, 330, 141, 392, 145, 446, 139, 520, 143, 520, 150);
    }

    static void Cielo(Graphics g, Random r, float ax, float ay, float bx, float by, float cx, float cy)
    {
        float x = (ax + bx + cx) / 3, y = (ay + by + cy) / 3;
        double sol = 1 - Math.Sqrt((x - SolX) * (x - SolX) / 3.2 + (y - SolY) * (y - SolY)) / 130;
        var c = Aspecto.Mezcla(Alto, Bajo, y / 125 + Math.Max(0, sol) * 0.65 + (r.NextDouble() - 0.5) * 0.07);
        Aspecto.Faceta(g, c, ax, ay, bx, by, cx, cy);
    }

    static void Suelo(Graphics g, Random r)
    {
        float antes = 104;
        for (int x = 0; x < 520; x += 26)
        {
            float ahora = 102 + r.Next(0, 6);
            for (int j = 0; j < 3; j++)
            {
                double luz = 1 - Math.Abs(x + 13 - SolX) / 330.0 - j * 0.24 + (r.NextDouble() - 0.5) * 0.16;
                var c = Aspecto.Mezcla(HierbaSombra, Hierba, luz);
                float a = j == 0 ? antes : 104 + j * 15, b = j == 0 ? ahora : 104 + j * 15, h = 119 + j * 15.5f;
                Aspecto.Faceta(g, c, x, a, x + 26, b, x, h);
                Aspecto.Faceta(g, Aspecto.Mezcla(c, HierbaSombra, 0.22), x + 26, b, x + 26, h, x, h);
            }
            antes = ahora;
        }
    }

    // Pisos de ramas con una cara al sol y otra en sombra.
    static void Pino(Graphics g, Random r, float x, float pie, float alto, Color c)
    {
        float ancho = alto * 0.25f;
        var sol = Aspecto.Mezcla(c, Bajo, 0.2);
        Aspecto.Poligono(g, Aspecto.Mezcla(c, Color.Black, 0.25), x - alto * 0.02f, pie, x + alto * 0.02f, pie, x + alto * 0.02f, pie - alto * 0.3f, x - alto * 0.02f, pie - alto * 0.3f);
        int pisos = alto > 60 ? 6 : 4;
        for (int i = 0; i < pisos; i++)
        {
            float t = i / (float)pisos, y = pie - alto * (0.12f + 0.74f * t), w = ancho * (1 - 0.8f * t) * (0.88f + (float)r.NextDouble() * 0.24f);
            float cima = Math.Max(pie - alto, y - alto * 0.3f), medio = x + w * 0.12f;
            bool derecha = x < SolX;
            Aspecto.Poligono(g, derecha ? c : sol, x, cima, x - w, y + alto * 0.03f, medio, y);
            Aspecto.Poligono(g, derecha ? sol : c, x, cima, medio, y, x + w, y + alto * 0.02f);
        }
    }

    static void Brizna(Graphics g, Random r, float x, float y)
    {
        double luz = 1 - Math.Abs(x - SolX) / 300.0 - (y - 121) / 30.0;
        float h = 4 + (float)r.NextDouble() * 6, d = (float)(r.NextDouble() - 0.4) * 4;
        Aspecto.Poligono(g, Aspecto.Mezcla(HierbaSombra, Color.FromArgb(196, 164, 78), luz + r.NextDouble() * 0.25), x - 0.8f, y, x + 0.8f, y, x + d, y - h);
    }

    // Las figuras se dibujan con los pies en (0, 0) y unos 22 de alto; "lado" es hacia donde miran.
    static void Figura(Graphics g, float x, float y, float e, int lado, Action dibujo)
    {
        var antes = g.Save();
        g.TranslateTransform(x, y);
        g.ScaleTransform(e * lado, e);
        dibujo();
        g.Restore(antes);
    }

    static void Vivo(Graphics g, float x, float y, float e, int lado, bool gorra)
    {
        Color ropa = Color.FromArgb(46, 44, 36), chaleco = Color.FromArgb(84, 78, 50), piel = Color.FromArgb(188, 146, 108), arma = Color.FromArgb(26, 26, 24);
        Figura(g, x, y, e, lado, () =>
        {
            Aspecto.Poligono(g, ropa, -3.4f, 0, -1.2f, 0, 0, -9, -2.8f, -9.6f);
            Aspecto.Poligono(g, ropa, 1.4f, 0, 3.8f, 0, 2.6f, -9.4f, -0.4f, -9);
            Aspecto.Poligono(g, chaleco, -3.4f, -9, 3, -9, 3.4f, -16.6f, -3, -17);
            Aspecto.Poligono(g, Aspecto.Mezcla(chaleco, Color.Black, 0.3), -3.4f, -10, -5.6f, -10.6f, -5.2f, -16, -3, -16.6f); // mochila
            Aspecto.Poligono(g, arma, 1, -13.4f, 11.6f, -15.4f, 11.6f, -14.5f, 5.4f, -13, 4.6f, -11, 3.6f, -11, 3.8f, -12.6f, 1, -12);
            Aspecto.Poligono(g, ropa, -1.4f, -16.4f, 1.6f, -16.4f, 6.4f, -13.4f, 5.8f, -12.4f, 1, -13.2f);
            Aspecto.Poligono(g, piel, -1.8f, -17, 1.8f, -17, 2.1f, -21, -1.9f, -21);
            Aspecto.Poligono(g, gorra ? Color.FromArgb(108, 92, 52) : ropa, -2.3f, -20.2f, gorra ? 4 : 2.3f, -20.2f, 2, -22.4f, -1.8f, -22.6f);
        });
    }

    static void Muerto(Graphics g, float x, float y, float e, int lado)
    {
        Color c = Color.FromArgb(48, 50, 40), piel = Color.FromArgb(92, 108, 74);
        Figura(g, x, y, e, lado, () =>
        {
            Aspecto.Poligono(g, c, -4, 0, -2, 0, 0, -9, -2.4f, -9.4f);
            Aspecto.Poligono(g, c, 1, 0, 3, 0, 1.8f, -9, -0.8f, -9);
            Aspecto.Poligono(g, c, -2.6f, -8.6f, 2, -8.6f, 3.8f, -16, -1, -16.8f);
            Aspecto.Poligono(g, piel, 1.8f, -15.8f, 9, -14.2f, 9, -13.2f, 2, -13.6f);
            Aspecto.Poligono(g, piel, 1.6f, -16.2f, 4.6f, -16, 5.4f, -19.6f, 2, -20);
        });
    }
}

// Una placa atornillada. Sigue siendo un boton normal: teclado, foco y lectores de pantalla.
class Placa : Button
{
    readonly bool grande;
    bool encima, abajo;

    public Placa(bool principal)
    {
        grande = principal;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
        Font = principal ? Aspecto.Titular(17F) : Aspecto.Letra(10F);
        Cursor = Cursors.Hand;
    }

    protected override void OnMouseEnter(EventArgs e) { encima = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { encima = abajo = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { abajo = e.Button == MouseButtons.Left; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { abajo = false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnKeyDown(KeyEventArgs e) { if (e.KeyCode == Keys.Space) { abajo = true; Invalidate(); } base.OnKeyDown(e); }
    protected override void OnKeyUp(KeyEventArgs e) { abajo = false; Invalidate(); base.OnKeyUp(e); }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { abajo = false; Invalidate(); base.OnLostFocus(e); }

    // Rectangulo con las esquinas cortadas, como la chapa.
    static GraphicsPath Chapa(float x, float y, float an, float al, float corte)
    {
        var p = new GraphicsPath();
        p.AddPolygon(new[] { new PointF(x + corte, y), new PointF(x + an - corte, y), new PointF(x + an, y + corte), new PointF(x + an, y + al - corte),
            new PointF(x + an - corte, y + al), new PointF(x + corte, y + al), new PointF(x, y + al - corte), new PointF(x, y + corte) });
        return p;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        float u = g.DpiX / 96f, baja = abajo ? u : 0;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Parent.BackColor);
        Color cara = grande ? Aspecto.Ocre : Aspecto.ChapaClara, texto = grande ? Aspecto.Tinta : Aspecto.Pintura;
        if (!Enabled) { cara = Aspecto.Mezcla(Aspecto.Chapa, Aspecto.ChapaClara, 0.35); texto = Aspecto.Mezcla(Aspecto.Chapa, Aspecto.Gastada, 0.6); }
        else if (abajo) cara = Aspecto.Mezcla(cara, Color.Black, 0.14);
        else if (encima) cara = Aspecto.Mezcla(cara, Color.White, grande ? 0.16 : 0.09);

        float corte = (grande ? 7 : 5) * u, an = Width - 2 * u, al = Height - 4 * u;
        if (Enabled)
            using (var p = Chapa(u, 3 * u, an, al, corte)) using (var b = new SolidBrush(Aspecto.ChapaOscura)) g.FillPath(b, p);
        using (var p = Chapa(u, u + baja, an, al, corte))
        {
            using (var b = new SolidBrush(cara)) g.FillPath(b, p);
            var antes = g.Clip;
            g.SetClip(p, CombineMode.Intersect);
            // El canto de arriba recoge la luz.
            using (var luz = new Pen(Aspecto.Mezcla(cara, Color.White, Enabled ? 0.3 : 0.06), u)) g.DrawLine(luz, 0, 1.5f * u + baja, Width, 1.5f * u + baja);
            if (grande && Enabled) Desgaste(g, u, baja);
            g.Clip = antes;
        }
        if (grande)
            foreach (var x in new[] { 15 * u, Width - 15 * u }) Tornillo(g, x, Height / 2f - u + baja, u, cara);
        if (Focused && ShowFocusCues)
            using (var p = Chapa(4 * u, 4 * u + baja, Width - 8 * u, Height - 10 * u, corte * 0.7f)) using (var l = new Pen(texto, u) { DashStyle = DashStyle.Dot }) g.DrawPath(l, p);
        TextRenderer.DrawText(g, Text, Font, new Rectangle(0, (int)(baja - u), Width, Height), texto,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
    }

    // Pintura saltada en dos esquinas, donde mas roza.
    void Desgaste(Graphics g, float u, float baja)
    {
        float w = Width, h = Height - 3 * u + baja, a = u + baja;
        var c = Aspecto.ChapaClara;
        Aspecto.Poligono(g, c, w - 74 * u, a, w - 66 * u, a + 2.4f * u, w - 57 * u, a + 1.4f * u, w - 49 * u, a + 3.6f * u, w - 38 * u, a + 1.6f * u, w - 33 * u, a);
        Aspecto.Poligono(g, c, w - 28 * u, a, w - 25 * u, a + 1.6f * u, w - 21 * u, a);
        Aspecto.Poligono(g, c, 30 * u, h, 35 * u, h - 2.6f * u, 43 * u, h - 1.6f * u, 50 * u, h - 3.8f * u, 58 * u, h - 1.4f * u, 66 * u, h);
        Aspecto.Poligono(g, c, 72 * u, h, 75 * u, h - 1.5f * u, 80 * u, h);
    }

    static void Tornillo(Graphics g, float x, float y, float u, Color cara)
    {
        using (var b = new SolidBrush(Aspecto.Mezcla(cara, Color.Black, 0.28))) g.FillEllipse(b, x - 3 * u, y - 3 * u, 6 * u, 6 * u);
        using (var p = new Pen(Aspecto.Mezcla(cara, Color.Black, 0.6), 1.2f * u)) g.DrawLine(p, x - 1.8f * u, y + 1.2f * u, x + 1.8f * u, y - 1.2f * u);
    }
}

// Los dibujos pequeños: carpeta, listo, novedad y atencion.
class Senal : Control
{
    string cual = "";
    public string Cual { get { return cual; } set { if (cual != value) { cual = value; Invalidate(); } } }

    public Senal() { SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true); TabStop = false; }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.Clear(Parent.BackColor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.ScaleTransform(Width / 28f, Height / 28f);
        Color ocre = Aspecto.Ocre, sombra = Aspecto.Mezcla(ocre, Color.Black, 0.3);
        if (cual == "carpeta")
        {
            Aspecto.Poligono(g, sombra, 3, 22, 3, 6, 11, 6, 13.5f, 9, 24, 9, 24, 22);
            Aspecto.Poligono(g, ocre, 3, 23, 6, 12, 27, 12, 24, 23);
        }
        else if (cual == "bien" || cual == "nueva")
        {
            var c = cual == "bien" ? Color.FromArgb(142, 170, 92) : ocre;
            Aspecto.Poligono(g, c, 9, 3, 19, 3, 25, 9, 25, 19, 19, 25, 9, 25, 3, 19, 3, 9);
            using (var p = new Pen(Aspecto.ChapaOscura, 3) { StartCap = LineCap.Square, EndCap = LineCap.Square, LineJoin = LineJoin.Miter })
                if (cual == "bien") g.DrawLines(p, new[] { new PointF(9, 14.5f), new PointF(12.7f, 18), new PointF(19, 10.5f) });
                else { g.DrawLine(p, 14, 19, 14, 10); g.DrawLines(p, new[] { new PointF(9.5f, 13.5f), new PointF(14, 9), new PointF(18.5f, 13.5f) }); }
        }
        else if (cual == "duda")
        {
            Aspecto.Poligono(g, ocre, 9, 3, 19, 3, 25, 9, 25, 19, 19, 25, 9, 25, 3, 19, 3, 9);
            using (var p = new Pen(Aspecto.ChapaOscura, 2.8f) { LineJoin = LineJoin.Miter })
                g.DrawLines(p, new[] { new PointF(10, 11.5f), new PointF(10, 8.4f), new PointF(18, 8.4f), new PointF(18, 13), new PointF(14, 13), new PointF(14, 17) });
            using (var b = new SolidBrush(Aspecto.ChapaOscura)) g.FillRectangle(b, 12.6f, 18.8f, 2.8f, 2.8f);
        }
        else if (cual == "ojo")
        {
            Aspecto.Poligono(g, Aspecto.Oxido, 14, 2.5f, 26.5f, 25, 1.5f, 25);
            using (var b = new SolidBrush(Aspecto.ChapaOscura)) { g.FillRectangle(b, 12.6f, 10, 2.8f, 7.5f); g.FillRectangle(b, 12.6f, 19.3f, 2.8f, 2.8f); }
        }
    }
}

// Los mensajes, con el mismo aspecto que la ventana.
class Cartel : Form
{
    Cartel(string texto, string titulo, bool atencion, bool pregunta)
    {
        Text = titulo;
        AutoScaleMode = AutoScaleMode.None;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = ShowInTaskbar = false;
        StartPosition = FormStartPosition.CenterParent;
        Aspecto.Vestir(this);
        Font = Aspecto.Letra(10.5F);

        int ancho = Aspecto.Px(364), x = Aspecto.Px(68);
        var cabe = TextRenderer.MeasureText(texto, Font, new Size(ancho - Aspecto.Px(8), 0), TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
        int alto = Math.Max(Aspecto.Px(34), cabe.Height + Aspecto.Px(6)), abajo = alto + Aspecto.Px(46);
        ClientSize = new Size(Aspecto.Px(450), alto + Aspecto.Px(98));
        var s = new Senal { Cual = atencion ? "ojo" : pregunta ? "duda" : "bien", Bounds = new Rectangle(Aspecto.Px(22), Aspecto.Px(20), Aspecto.Px(30), Aspecto.Px(30)) };
        var t = new Label { Text = texto, UseMnemonic = false, Bounds = new Rectangle(x, Aspecto.Px(24), ancho, alto) };
        var si = new Placa(false) { Text = pregunta ? "Sí" : "Aceptar", DialogResult = pregunta ? DialogResult.Yes : DialogResult.OK,
            Bounds = new Rectangle(Aspecto.Px(pregunta ? 206 : 322), abajo, Aspecto.Px(108), Aspecto.Px(34)) };
        Controls.AddRange(new Control[] { s, t, si });
        AcceptButton = si;
        CancelButton = si;
        if (!pregunta) return;
        var no = new Placa(false) { Text = "No", DialogResult = DialogResult.No, Bounds = new Rectangle(Aspecto.Px(322), abajo, Aspecto.Px(108), Aspecto.Px(34)) };
        Controls.Add(no);
        CancelButton = no;
    }

    public static void Decir(IWin32Window padre, string texto, bool atencion) { Abrir(padre, texto, atencion, false); }
    public static bool Preguntar(IWin32Window padre, string texto) { return Abrir(padre, texto, false, true) == DialogResult.Yes; }

    static DialogResult Abrir(IWin32Window padre, string texto, bool atencion, bool pregunta)
    {
        using (var c = new Cartel(texto, "SurrounDeadCoop", atencion, pregunta))
        {
            if (padre == null) c.StartPosition = FormStartPosition.CenterScreen;
            return c.ShowDialog(padre);
        }
    }
}
