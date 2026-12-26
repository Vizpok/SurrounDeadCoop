-- Lo que ve el jugador: boton en el menu, panel de multijugador, avisos, lista de
-- jugadores y una marca con el nombre encima del companero.
local U = require("util")
local Config = require("config")
local I = require("interfaz")
local Codigo = require("codigo")
local Conexion = require("conexion")
local Heridos = require("heridos")

local Pantallas = {}
Pantallas.REVISION_MS = 250
Pantallas.MARCAS_MS = 33

local AVISO_MS = 7000
local ALTURA_MARCA = 110 -- centimetros sobre el centro del personaje

local menuVisto          -- el ultimo menu encontrado, para no buscarlo otra vez
local menuHecho          -- nombre del ultimo menu al que se le puso el boton
local panel              -- { ventana, cual, muerto, estado, codigo, raton }
local salaVista = false  -- la sala del anfitrion ya ha salido sola en este mapa
local hud                -- { ventana, aviso, textoAviso, lista, textoLista, marcas }
local aviso              -- { texto, ms }: sobrevive al cambio de mapa
local lineas, otros = nil, {}

-- Unreal destruye las ventanas al cambiar de mapa.
function Pantallas.reiniciar()
    menuVisto, menuHecho, panel, hud, lineas, otros = nil, nil, nil, nil, nil, {}
    salaVista = false
    I.olvidarBotones()
end

function Pantallas.avisar(texto) aviso = { texto = texto, ms = AVISO_MS } end

-- Panel -----------------------------------------------------------------------

local function raton(gi, si) Conexion.modoRaton(I.mando(gi), si) end

function Pantallas.cerrarPanel()
    local p = panel
    panel = nil
    if not p then return end
    I.cerrar(p.ventana)
    local gi = Conexion.instancia()
    if p.raton and gi then raton(gi, false) end -- solo si lo encendio este panel
end

-- Que panel toca. Los de FIJOS salen solos y no se pueden cerrar.
local FIJOS = { muerte = true, sala = true }
local function cualToca(e)
    if e.fase == "conectando" then return "conectando" end
    if e.modo ~= "solo" and e.muerto then return "muerte" end
    if e.modo == "anfitrion" then return e.enPartida and "anfitrion" or "salaPropia" end
    if e.modo == "invitado" then return e.conCuerpo and "invitado" or "sala" end
    return e.enPartida and "jugandoSolo" or "inicio"
end

local function conPing(j) return j.ping and "  " .. j.ping .. " ms" or "" end

local function jugadoresEnSala()
    local texto = {}
    for _, j in ipairs(Conexion.sala()) do texto[#texto + 1] = j.nombre .. "  -  " .. j.estado .. conPing(j) end
    return #texto > 0 and table.concat(texto, "\n") or "..."
end

local ESTADOS = {
    conectando = function() return "Conectando... puede tardar un minuto." end,
    muerte = function(e) return e.muerto == "reapareciendo" and "Reapareciendo..." or "Los demás siguen jugando." end,
    salaPropia = jugadoresEnSala,
    sala = jugadoresEnSala,
    anfitrion = function() return "Partida abierta: los demás ya pueden unirse." end,
    invitado = function() return "Estás en la partida del anfitrión." end,
    jugandoSolo = function() return "Para jugar con otra persona, guarda y vuelve al menú principal." end,
    inicio = function() return aviso and aviso.texto or "" end,
}

local function apartado(p, lista, titulo, explicacion)
    I.apilar(lista, I.texto(p.ventana, titulo, 20, I.VERDE), 28)
    I.apilar(lista, I.texto(p.ventana, explicacion, 13, I.GRIS), 4)
end

local function boton(gi, lista, texto, accion) I.apilar(lista, I.boton(gi, texto, 18, accion), 12) end

local function miCodigo(p, lista)
    if Config.RED_LOCAL then return end
    I.apilar(lista, I.caja(p.ventana, Codigo.propio() or "Míralo en Steam, en Detalles de la cuenta", nil, true), 10)
end

local function pulsarUnirse()
    local codigo = I.leer(panel.codigo):gsub("%s+", "")
    if Conexion.unirse(codigo) then Codigo.recordar(codigo) end
end

local CONTENIDO = {
    conectando = function(gi, _, lista) boton(gi, lista, "Cancelar", Conexion.salir) end,

    inicio = function(gi, p, lista)
        apartado(p, lista, "Crear partida", Config.RED_LOCAL and "Red local: los demás necesitan la IP de esta PC."
            or "Este es tu código. Haz clic, cópialo con Ctrl+C y pásaselo a los demás.")
        miCodigo(p, lista)
        boton(gi, lista, "Crear partida", Conexion.crear)
        apartado(p, lista, "Unirse", "Pega aquí con Ctrl+V el código del anfitrión, cuando él ya esté en su sala de espera.")
        local antes = Codigo.ultimo()
        p.codigo = I.caja(p.ventana, antes ~= "" and antes or Config.DIRECCION_ANFITRION, "Código del anfitrión")
        I.apilar(lista, p.codigo, 10)
        boton(gi, lista, "Unirse", pulsarUnirse)
    end,

    salaPropia = function(gi, p, lista)
        apartado(p, lista, "Tu código", "Haz clic, cópialo con Ctrl+C y pásaselo a los demás.")
        miCodigo(p, lista)
        apartado(p, lista, "Jugadores", "Cuando estéis todos, pulsa Empezar y elige New o Load. Ellos aparecerán a tu lado.")
    end,

    sala = function(_, p, lista)
        apartado(p, lista, "Jugadores", "Aparecerás junto al anfitrión en cuanto entre en su partida. No tienes que hacer nada.")
    end,

    muerte = function(gi, _, lista, e)
        if e.muerto == "reapareciendo" then return end
        boton(gi, lista, "Reaparecer en un sitio al azar", function() Conexion.reaparecer(true) end)
        if e.modo == "invitado" then
            boton(gi, lista, "Reaparecer junto al anfitrión", function() Conexion.reaparecer(false) end)
        elseif e.conPuntoPropio then
            boton(gi, lista, "Reaparecer en mi punto", function() Conexion.reaparecer(false) end)
        end
    end,

    anfitrion = function(gi, p, lista)
        apartado(p, lista, "Tu partida", "Tu código, para los demás:")
        miCodigo(p, lista)
        boton(gi, lista, "Dar personaje a quien no tenga", Conexion.forzarPersonaje)
    end,
}

local TITULOS = { muerte = "HAS MUERTO", sala = "SALA DE ESPERA", salaPropia = "SALA DE ESPERA" }

function Pantallas.abrirPanel()
    local gi = Conexion.instancia()
    if not gi or not I.mando(gi) then return end
    Pantallas.cerrarPanel()
    local e = Conexion.estado()
    local cual = cualToca(e)
    local v = I.ventana(gi, I.VISIBLE)
    local p = { ventana = v, cual = cual, muerto = e.muerto }
    I.fondoCompleto(v, cual == "sala" and 1 or 0.6)
    local recuadro, lista = I.recuadro(v, 40, 0.95)
    I.colocar(v, recuadro, 0.5, 0.5)
    I.apilar(lista, I.texto(v, TITULOS[cual] or "MULTIJUGADOR", 32))
    if CONTENIDO[cual] then CONTENIDO[cual](gi, p, lista, e) end
    p.estado = I.texto(v, ESTADOS[cual](e), 15)
    I.apilar(lista, p.estado, 24)
    if cual == "salaPropia" then
        boton(gi, lista, "Empezar", Pantallas.cerrarPanel)
        boton(gi, lista, "Cerrar la partida", Conexion.salir)
    elseif cual == "sala" or cual == "invitado" or (cual == "muerte" and e.modo == "invitado") then
        boton(gi, lista, "Salir de la partida", Conexion.salir)
    end
    if not FIJOS[cual] and cual ~= "salaPropia" and cual ~= "conectando" then
        boton(gi, lista, "Volver", Pantallas.cerrarPanel)
    end
    v.widget:AddToViewport(200)
    if not I.mando(gi).bShowMouseCursor then
        raton(gi, true)
        p.raton = true
    end
    -- Al morir, el raton lo enciende el juego: al volver a vivir hay que apagarlo igual.
    p.raton = p.raton or cual == "muerte"
    panel = p
end

function Pantallas.alternarPanel()
    if panel and I.enPantalla(panel.ventana) then
        if not FIJOS[panel.cual] then Pantallas.cerrarPanel() end
    else
        Pantallas.abrirPanel()
    end
end

local function revisarPanel(e)
    if panel and not I.enPantalla(panel.ventana) then panel = nil end
    local cual = cualToca(e)
    if FIJOS[cual] then
        -- El juego puede tomar el raton por su cuenta mientras carga por detras.
        local gi = Conexion.instancia()
        if panel and panel.cual == cual and gi and I.mando(gi) and not I.mando(gi).bShowMouseCursor then
            raton(gi, true)
            panel.raton = true
        end
        if not panel then return Pantallas.abrirPanel() end
    elseif panel and FIJOS[panel.cual] then
        return Pantallas.cerrarPanel()
    elseif cual == "salaPropia" and menuHecho and not salaVista then
        salaVista = true -- la primera vez sale sola; despues, con F7 o el boton del menu
        if not panel then return Pantallas.abrirPanel() end
    end
    if not panel then return end
    if panel.cual ~= cual or panel.muerto ~= e.muerto then
        -- Al empezar a jugar sobra el panel; en lo demas, otra situacion, otros botones.
        if cual == "anfitrion" or cual == "invitado" then return Pantallas.cerrarPanel() end
        return Pantallas.abrirPanel()
    end
    I.escribir(panel.estado, ESTADOS[cual](e))
end

-- Avisos, jugadores y marcas --------------------------------------------------

local function crearHud(gi)
    local v = I.ventana(gi, I.SOLO_VER)
    local h = { ventana = v, marcas = {} }
    local caja, dentro = I.recuadro(v, 14, 0.8)
    h.aviso, h.textoAviso = caja, I.texto(v, "", 18)
    I.apilar(dentro, h.textoAviso)
    I.colocar(v, caja, 0.5, 0, 0, 110)
    caja, dentro = I.recuadro(v, 14, 0.8)
    h.ayuda, h.textoAyuda = caja, I.texto(v, "", 20)
    I.apilar(dentro, h.textoAyuda)
    I.colocar(v, caja, 0.5, 0.72)
    caja, dentro = I.recuadro(v, 10, 0.55)
    h.lista, h.textoLista = caja, I.texto(v, "", 14)
    I.apilar(dentro, h.textoLista)
    I.colocar(v, caja, 1, 0, -20, 260)
    v.widget:AddToViewport(150)
    return h
end

local function mostrar(caja, texto, contenido)
    caja:SetVisibility(contenido and I.SOLO_VER or I.OCULTO)
    if contenido then I.escribir(texto, contenido) end
end

local function distancia(a, b)
    local p, q = a:K2_GetActorLocation(), b:K2_GetActorLocation()
    return math.floor(math.sqrt((p.X - q.X) ^ 2 + (p.Y - q.Y) ^ 2 + (p.Z - q.Z) ^ 2) / 100 + 0.5)
end

local function describirJugadores(e)
    otros = {}
    if e.modo == "solo" then return nil end
    local texto = { "COOPERATIVO  (F7)" }
    for _, j in ipairs(Conexion.companeros()) do
        local donde = "entrando..."
        if j.cuerpo and j.muerto then donde = "ha muerto"
        elseif j.cuerpo and e.cuerpo then
            local m = distancia(e.cuerpo, j.cuerpo)
            local h = Heridos.estado(j.cuerpo)
            donde = m .. " m" .. (h and "  (herido)" or "")
            otros[#otros + 1] = { nombre = j.nombre, cuerpo = j.cuerpo, metros = m, herido = h, ping = j.ping }
        end
        texto[#texto + 1] = j.nombre .. "  -  " .. donde .. conPing(j)
    end
    if #texto == 1 then texto[2] = e.modo == "anfitrion" and "Esperando a los demás" or "Entrando..." end
    return table.concat(texto, "\n")
end

-- Lo que tiene que saber el herido, o quien esta a su lado.
local CERCA = 4 -- metros
local function describirAyuda(e)
    if e.modo == "solo" or not e.cuerpo or e.muerto then return nil end
    local yo = Heridos.estado(e.cuerpo)
    if yo then
        if yo.porcentaje > 0 then return "Te están reanimando...  " .. yo.porcentaje .. " %" end
        return "ESTÁS HERIDO\nUn compañero puede reanimarte agachándose a tu lado.  " .. yo.segundos .. " s"
    end
    for _, j in ipairs(otros) do
        if j.herido and j.metros <= CERCA then
            if j.herido.porcentaje > 0 then return "Reanimando a " .. j.nombre .. "...  " .. j.herido.porcentaje .. " %" end
            return "Agáchate junto a " .. j.nombre .. " para reanimar"
        end
    end
    return nil
end

local function revisarHud(gi, e)
    if aviso then
        aviso.ms = aviso.ms - Pantallas.REVISION_MS
        if aviso.ms <= 0 then aviso = nil end
    end
    lineas = Config.LISTA_JUGADORES and describirJugadores(e) or nil
    if not hud or not I.enPantalla(hud.ventana) then
        hud = nil
        if not aviso and not lineas then return end
        if not I.mando(gi) then return end
        hud = crearHud(gi)
    end
    mostrar(hud.aviso, hud.textoAviso, aviso and not panel and aviso.texto) -- el panel ya lo dice
    mostrar(hud.lista, hud.textoLista, lineas)
    mostrar(hud.ayuda, hud.textoAyuda, describirAyuda(e))
    for i = #otros + 1, #hud.marcas do hud.marcas[i].texto:SetVisibility(I.OCULTO) end
end

-- Se llama muchas veces por segundo: solo trabaja si hay un companero en el mundo.
function Pantallas.moverMarcas()
    if #otros == 0 or not hud or not Config.MARCA_COMPANERO then return end
    U.intentar("marcas", function()
        local gi = Conexion.instancia()
        if not gi or not I.enPantalla(hud.ventana) then return end
        local mando, pantalla = I.mando(gi), U.buscar("/Script/UMG.Default__WidgetLayoutLibrary")
        for i, j in ipairs(otros) do
            local m = hud.marcas[i]
            if not m then
                m = { texto = I.texto(hud.ventana, "", 14, I.VERDE) }
                m.hueco = I.colocar(hud.ventana, m.texto, 0, 0)
                m.hueco:SetAlignment({ X = 0.5, Y = 1 })
                hud.marcas[i] = m
            end
            local punto, delante = {}, false
            if U.valido(j.cuerpo) then
                local p = j.cuerpo:K2_GetActorLocation()
                delante = pantalla:ProjectWorldLocationToWidgetPosition(mando,
                    { X = p.X, Y = p.Y, Z = p.Z + ALTURA_MARCA }, punto, false)
            end
            m.texto:SetVisibility(delante and I.SOLO_VER or I.OCULTO)
            if delante then
                m.hueco:SetPosition({ X = punto.X, Y = punto.Y })
                local nuevo = j.nombre .. "  " .. j.metros .. " m" .. conPing(j)
                if j.herido then nuevo = nuevo .. "\nHERIDO  " .. j.herido.segundos .. " s" end
                if m.ultimo ~= nuevo then
                    m.ultimo = nuevo
                    I.escribir(m.texto, nuevo)
                end
            end
        end
    end)
end

-- Menu principal --------------------------------------------------------------

-- Buscar el menu es caro: jugando, o en la partida de otro, no hace falta.
local function revisarMenu(gi, e)
    if U.valido(menuVisto) and menuVisto:IsInViewport() then return end
    menuVisto = nil
    if e.enPartida or e.muerto or e.modo == "invitado" then return end
    local menu = FindFirstOf("MenuWidget_C")
    if not U.valido(menu) or not menu:IsInViewport() then return end
    menuVisto = menu
    local nombre = menu:GetFullName()
    if nombre == menuHecho then return end
    menuHecho = nombre -- un solo intento por menu; F7 abre el panel igualmente
    I.botonDeMenu(gi, menu, "Multijugador", Pantallas.abrirPanel)
end

function Pantallas.revisar()
    local gi = Conexion.instancia()
    if not gi then return end
    U.intentar("pantallas", function()
        local e = Conexion.estado()
        U.intentar("boton del menu", function() revisarMenu(gi, e) end)
        revisarPanel(e)
        revisarHud(gi, e)
    end)
end

return Pantallas
