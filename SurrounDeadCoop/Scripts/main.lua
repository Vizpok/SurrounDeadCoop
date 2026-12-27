-- SurrounDeadCoop: BORRADOR. Probado como anfitrion con una sola PC; falta con dos.
-- Requiere UE4SS 4.0 o posterior (Unreal 5.6). Debe estar en las DOS PCs.
local Config = require("config")
local U = require("util")
local Objetos = require("objetos")
local Zombis = require("zombis")
local Correo = require("correo")
local ZombisRed = require("zombis_red")
local JugadoresRed = require("jugadores_red")
local Heridos = require("heridos")
local Movimiento = require("movimiento")
local Durabilidad = require("durabilidad")
local Ganchos = require("ganchos")
local Combate = require("combate")
local Inventario = require("inventario")
local Puertas = require("puertas")
local Mundo = require("mundo")
local Medico = require("medico")
local Estado = require("estado")
local Agua = require("agua")
local Equipo = require("equipo")
local Interaccion = require("interaccion")
local Vehiculos = require("vehiculos")
local Mochilas = require("mochilas")
local MiProgreso = require("miprogreso")
local Conexion = require("conexion")
local Pantallas = require("pantallas")

local NECESARIAS = {
    "RegisterBeginPlayPreHook", "RegisterBeginPlayPostHook", "RegisterLoadMapPreHook",
    "RegisterLoadMapPostHook", "LoopInGameThreadWithDelay", "ExecuteInGameThread",
}
for _, nombre in ipairs(NECESARIAS) do
    if type(_G[nombre]) ~= "function" then
        U.log("Falta %s: hace falta UE4SS 4.0 o posterior. Mod detenido.", nombre)
        return
    end
end

-- Clasifica cada clase una sola vez: "objeto", "zombi", "jefe", "contenedor", "puerta", una
-- de Puertas.ELECTRICAS, una de Conexion.CLASES o false.
local SUELTAS = { zombi = Zombis.CLASE, jefe = ZombisRed.JEFE, contenedor = Objetos.CONTENEDOR,
    puerta = Puertas.CLASE, vehiculo = Vehiculos.CLASE }
for tipo, p in pairs(Puertas.ELECTRICAS) do SUELTAS[tipo] = p.clase end
local tipos = {}
local function clasificar(clase, ruta)
    local tipo = tipos[ruta]
    if tipo == nil then
        tipo = false
        for _, base in ipairs(Objetos.BASES) do
            local c = U.buscar(base.clase)
            if c and clase:IsChildOf(c) then tipo = "objeto" end
        end
        for _, lista in ipairs({ SUELTAS, Conexion.CLASES }) do
            for nombre, rutaClase in pairs(lista) do
                local c = U.buscar(rutaClase)
                if c and clase:IsChildOf(c) then tipo = nombre end
            end
        end
        tipos[ruta] = tipo
    end
    return tipo
end

-- acciones: [tipo] = funcion. Un solo aviso para todas: nacen miles de actores.
local function alNacer(acciones)
    return function(contexto)
        U.intentar("BeginPlay", function()
            local actor = contexto:get()
            local clase = actor:GetClass()
            local ruta = clase:GetFullName()
            local accion = acciones[clasificar(clase, ruta)]
            if not accion then return end
            local modo = U.modo(actor)
            if modo == "solo" and clasificar(clase, ruta) ~= "valle" then return end -- la partida individual no se toca
            accion(actor, clase, ruta, modo)
        end)
    end
end
local despuesDeNacer = {}

if Config.REPLICAR_OBJETOS then
    RegisterBeginPlayPreHook(alNacer({ objeto = Objetos.alNacer, contenedor = Objetos.alNacerContenedor }))
    ExecuteInGameThread(Objetos.prepararClases)
end

if Config.MUERTE_ZOMBI then
    LoopInGameThreadWithDelay(Config.REVISION_ZOMBIS_MS, Zombis.revisarTodos)
end

-- Los avisos viajan a los invitados que conoce la conexion: sin ella no hay a quien.
local zombisEnRed = Config.CONEXION and (Config.ASPECTO_ZOMBI or Config.ATAQUES_ZOMBI)
if zombisEnRed then
    ZombisRed.engancharMensajes()
    LoopInGameThreadWithDelay(ZombisRed.REVISION_ASPECTO_MS, function()
        U.intentar("revisar zombis en red", function() ZombisRed.revisar(Conexion.invitados()) end)
    end)
    if Config.ATAQUES_ZOMBI then
        LoopInGameThreadWithDelay(Config.REVISION_ANIMACION_MS, ZombisRed.revisarAnimaciones)
    end
    despuesDeNacer.jefe = function(actor, clase, _, modo)
        if modo == "invitado" then Movimiento.suavizarClase(clase) end
        ZombisRed.alNacer(actor, modo)
    end
end
if Config.MUERTE_ZOMBI or zombisEnRed then
    despuesDeNacer.zombi = function(actor, clase, _, modo)
        if modo == "invitado" then Movimiento.suavizarClase(clase) end
        if Config.MUERTE_ZOMBI then Zombis.alNacer(actor, modo) end
        if zombisEnRed then ZombisRed.alNacer(actor, modo) end
    end
end

if Config.CONEXION and Config.ASPECTO_JUGADOR then
    JugadoresRed.engancharMensajes()
    LoopInGameThreadWithDelay(JugadoresRed.REVISION_MS, function()
        U.intentar("revisar personajes en red", function()
            local invitados = Conexion.invitados()
            JugadoresRed.revisar(invitados, #invitados > 0 and Conexion.cuerpos() or {})
        end)
    end)
end

if Config.CONEXION and Config.HERIDOS then
    Heridos.cuerpos = Conexion.cuerpos
    Heridos.engancharMensajes()
    LoopInGameThreadWithDelay(Heridos.REVISION_MS, function()
        U.intentar("revisar heridos", function()
            local e = Conexion.estado()
            Heridos.revisar(e.modo, Conexion.invitados(), e.cuerpo)
        end)
    end)
end

if Config.CONEXION then
    LoopInGameThreadWithDelay(Correo.REPARTO_MS, Correo.repartir)
    for tipo, accion in pairs(Conexion.alNacer) do
        despuesDeNacer[tipo] = function(actor, clase, _, modo)
            if tipo == "jugador" and modo == "anfitrion" and Config.HERIDOS then Heridos.enganchar() end
            if tipo == "jugador" then Movimiento.enganchar() end
            if tipo == "jugador" and modo == "invitado" then
                Durabilidad.enganchar()
                Movimiento.suavizar(actor)
                Movimiento.suavizarClase(clase)
            end
            accion(actor, modo)
        end
    end
    Conexion.engancharNiveles()
    if Config.GUARDAR_INVITADOS then
        Conexion.enganchar()
        LoopInGameThreadWithDelay(MiProgreso.REVISION_MS, function()
            U.intentar("guardar tu progreso", Conexion.guardarProgreso)
        end)
    end
    Movimiento.engancharMensajes()
    Combate.enganchar()
    Inventario.enganchar()
    Puertas.enganchar(Conexion.invitados)
    Mundo.enganchar(Conexion.devolverRaton)
    Medico.enganchar()
    Estado.enganchar()
    despuesDeNacer.puerta = Puertas.alNacer
    for tipo in pairs(Puertas.ELECTRICAS) do despuesDeNacer[tipo] = Puertas.alNacerElectrica(tipo) end
    LoopInGameThreadWithDelay(Ganchos.ESPERAS_MS, Ganchos.pasarTiempo)
    LoopInGameThreadWithDelay(Ganchos.REVISION_MS, function()
        U.intentar("revisar avisos del juego", function()
            local modo = Conexion.estado().modo
            Ganchos.revisar(modo) -- en "solo" hay uno: el de guardar
        end)
    end)
    LoopInGameThreadWithDelay(Puertas.REVISION_MS, function()
        U.intentar("revisar puertas", function()
            local modo = Conexion.estado().modo
            if modo ~= "solo" then Puertas.revisar(modo, Conexion.invitados()) end
        end)
    end)
    LoopInGameThreadWithDelay(Medico.REVISION_MS, function()
        U.intentar("revisar salud", function() Medico.revisar(Conexion.estado().modo, Conexion.invitados()) end)
    end)
    LoopInGameThreadWithDelay(Agua.REVISION_MS, function()
        U.intentar("revisar el agua", function() Conexion.conCuerpoPropio(Agua.revisar) end)
    end)
    LoopInGameThreadWithDelay(Estado.REVISION_MS, function()
        U.intentar("revisar el estado", function()
            Estado.revisar(Conexion.estado().modo, Conexion.invitados(), Conexion.conCuerpoPropio)
        end)
    end)
    LoopInGameThreadWithDelay(Estado.CADA_IMAGEN_MS, function()
        U.intentar("medir el paso", function() if Conexion.soyInvitado() then Estado.cadaImagen(Conexion.propio()) end end)
    end)
    LoopInGameThreadWithDelay(Movimiento.REVISION_MS, Conexion.revisarMovimiento)
    LoopInGameThreadWithDelay(Conexion.REVISION_MS, Conexion.revisar)
    LoopInGameThreadWithDelay(Equipo.REVISION_MS, function()
        U.intentar("revisar el equipo", function()
            if Conexion.estado().modo == "invitado" then Equipo.revisar(Conexion.cuerpos()) end
        end)
    end)

    if Config.VEHICULOS then
        Vehiculos.cuerpos = Conexion.cuerpos
        Conexion.enCoche = Vehiculos.enCoche
        Mundo.otrosAvisos = Vehiculos.alMensaje
        Vehiculos.enganchar()
        despuesDeNacer.vehiculo = Vehiculos.alNacer
        LoopInGameThreadWithDelay(Vehiculos.REVISION_MS, function()
            U.intentar("revisar coches", function() Vehiculos.revisar(Conexion.propio()) end)
        end)
    end

    LoopInGameThreadWithDelay(Interaccion.REVISION_MS, function()
        U.intentar("revisar textos", function() Conexion.conCuerpoPropio(Interaccion.revisar) end)
    end)

    local function tecla(cual, nombre, accion, sinControl)
        local function pulsada()
            ExecuteInGameThread(function()
                -- Sin U.intentar: aqui hay que avisar cada vez que se pulsa.
                local ok, err = pcall(accion)
                if not ok then U.log("FALLO al %s: %s", nombre, tostring(err)) end
            end)
        end
        if sinControl then RegisterKeyBind(cual, pulsada)
        else RegisterKeyBind(cual, { ModifierKey.CONTROL }, pulsada) end
    end
    tecla(Key.F9, "crear partida", Conexion.crear)
    tecla(Key.F10, "unirse", function() Conexion.unirse() end)
    tecla(Key.F11, "forzar personaje", Conexion.forzarPersonaje)
    if Config.VEHICULOS then
        tecla(Key.G, "cambiar de asiento", function() Vehiculos.cambiarAsiento(Conexion.propio()) end, true)
    end

    if Config.PANTALLAS then
        U.alAvisar = Pantallas.avisar
        Conexion.pantallaDeMuerte = true
        LoopInGameThreadWithDelay(Pantallas.REVISION_MS, Pantallas.revisar)
        LoopInGameThreadWithDelay(Pantallas.MARCAS_MS, Pantallas.moverMarcas)
        tecla(Key.F7, "abrir el panel", Pantallas.alternarPanel, true)
    end
end

RegisterBeginPlayPostHook(alNacer(despuesDeNacer))

RegisterLoadMapPreHook(function()
    if Config.REPLICAR_OBJETOS then Objetos.prepararClases() end
    Objetos.reiniciar()
    Zombis.reiniciar()
    Correo.reiniciar()
    ZombisRed.reiniciar()
    JugadoresRed.reiniciar()
    Heridos.reiniciar()
    Pantallas.reiniciar()
    Movimiento.reiniciar()
    Equipo.reiniciar()
    Interaccion.reiniciar()
    Vehiculos.reiniciar()
    Ganchos.reiniciar()
    Combate.reiniciar()
    Inventario.reiniciar()
    Puertas.reiniciar()
    Mundo.reiniciar()
    Medico.reiniciar()
    Estado.reiniciar()
    Agua.reiniciar()
    Conexion.reiniciar()
end)

-- Al terminar de cargar ya existe la GameInstance donde anclar las clases.
RegisterLoadMapPostHook(function()
    if Config.REPLICAR_OBJETOS then Objetos.prepararClases() end
    Movimiento.suavizarClase(U.buscar(Movimiento.CLASE))
    Conexion.alCargarMapa()
end)

-- Ctrl+F8: resumen en UE4SS.log, para comparar las dos PCs.
RegisterKeyBind(Key.F8, { ModifierKey.CONTROL }, function()
    U.log(Objetos.resumen())
    U.log(Zombis.resumen())
    U.log(ZombisRed.resumen())
    U.log(JugadoresRed.resumen())
    U.log(Heridos.resumen())
    U.log(Movimiento.resumen())
    U.log(Durabilidad.resumen())
    U.log(Equipo.resumen())
    U.log(Interaccion.resumen())
    U.log(Vehiculos.resumen())
    U.log(Combate.resumen())
    U.log(Inventario.resumen())
    U.log(Puertas.resumen())
    U.log(Mundo.resumen())
    U.log(Medico.resumen())
    U.log(Estado.resumen())
    U.log(Agua.resumen())
    U.log(Ganchos.resumen())
    U.log(Mochilas.resumen())
    U.log(Conexion.resumen())
end)

U.log("Cargado (borrador).")
