-- Mensajes del anfitrion al invitado: un numero y una referencia a cualquier objeto.
--
-- Usa ClientReceiveLocalizedMessage, un aviso fiable y ordenado que trae Unreal. Con la
-- clase EngineMessage y un numero que ella no conoce, el juego no hace nada con el. Los
-- unicos que conoce son 1, 2, 4, 7 y 16; aqui el menor posible es BASE.
local U = require("util")

local Correo = {}

local AVISO = "/Script/Engine.PlayerController:ClientReceiveLocalizedMessage"
local CLASE = "/Script/Engine.EngineMessage"
local BASE = 134217728 -- 2^27: cuatro bits para el tipo y 27 para el valor
Correo.VALOR_MAXIMO = BASE - 1

-- Unreal corta la conexion si se juntan 512 mensajes fiables sin confirmar. Pasa sin querer
-- cuando el invitado se queda parado cargando algo. Por eso salen poco a poco, y se paran
-- si el invitado deja de dar senales.
Correo.REPARTO_MS = 50
local POR_REPARTO = 10
local SIN_SENALES_MS = 500
local MAXIMO_EN_COLA = 40   -- lo que no quepa se perdera: quien envia lo repite cada poco
local CADUCIDAD_MS = 1000   -- un ataque que llega mas tarde ya no sirve
local URGENTES_SIEMPRE = 2  -- salen aunque el reparto este gastado: un ataque no puede esperar
local DEUDA_MAXIMA = -60

local colas = {} -- [nombre del mando] = { mando, normales, urgentes, saldo, senal, callado }

function Correo.reiniciar() colas = {} end

-- grupo: lista de { tipo de 1 a 15, valor de 0 a VALOR_MAXIMO, objeto o nil }. Sale entero y
-- sin mezclarse con otros; si su primer objeto deja de existir, no sale. false si no cabe;
-- lo imprescindible, que nadie va a repetir, cabe siempre.
function Correo.enviar(mando, grupo, urgente, imprescindible)
    for _, m in ipairs(grupo) do
        assert(m[1] >= 1 and m[1] <= 15 and m[2] >= 0 and m[2] <= Correo.VALOR_MAXIMO, "mensaje fuera de rango")
    end
    local nombre = mando:GetFullName()
    local c = colas[nombre] or { mando = mando, normales = {}, urgentes = {}, saldo = 0, callado = 0 }
    colas[nombre] = c
    local cola = urgente and c.urgentes or c.normales
    if #cola >= MAXIMO_EN_COLA and not imprescindible then return false end
    cola[#cola + 1] = { mensajes = grupo, edad = 0 }
    return true
end

local function daSenales(c)
    local ok, senal = pcall(function() return c.mando.NetConnection.LastReceiveTime end)
    if not ok or type(senal) ~= "number" then return true end
    c.callado = senal == c.senal and c.callado + Correo.REPARTO_MS or 0
    c.senal = senal
    return c.callado < SIN_SENALES_MS
end

local function quitarCaducados(c)
    while #c.urgentes > 0 and c.urgentes[1].edad > CADUCIDAD_MS do table.remove(c.urgentes, 1) end
end

local function sacar(c, clase)
    quitarCaducados(c)
    local cola = #c.urgentes > 0 and c.urgentes or c.normales
    if #cola == 0 then return false end
    local mensajes = table.remove(cola, 1).mensajes
    if mensajes[1][3] and not U.valido(mensajes[1][3]) then return true end
    for _, m in ipairs(mensajes) do
        if m[3] == nil or U.valido(m[3]) then
            c.mando:ClientReceiveLocalizedMessage(clase, m[1] * BASE + m[2], nil, nil, m[3])
        end
    end
    c.saldo = c.saldo - #mensajes
    return true
end

function Correo.repartir()
    if next(colas) == nil then return end
    local clase = U.buscar(CLASE)
    for nombre, c in pairs(colas) do
        if not clase or not U.existe(c.mando) then
            colas[nombre] = nil
        else
            for _, u in ipairs(c.urgentes) do u.edad = u.edad + Correo.REPARTO_MS end
            c.saldo = math.min(POR_REPARTO, c.saldo + POR_REPARTO)
            U.intentar("repartir mensajes", function()
                if not daSenales(c) then return end
                for _ = 1, URGENTES_SIEMPRE do
                    quitarCaducados(c)
                    if #c.urgentes == 0 or c.saldo <= DEUDA_MAXIMA then break end
                    sacar(c, clase)
                end
                while c.saldo > 0 and sacar(c, clase) do end
            end)
        end
    end
end

local acciones, enganchado = {}, false

-- nuevas: [tipo] = funcion(valor, objeto, mando propio). "objeto" es nil si aun no ha llegado.
-- Cada modulo anade las suyas; el aviso del juego se engancha una sola vez.
function Correo.recibir(nuevas)
    for tipo, accion in pairs(nuevas) do
        assert(not acciones[tipo], "tipo de mensaje repetido")
        acciones[tipo] = accion
    end
    if enganchado then return end
    enganchado = true
    U.intentar("enganchar mensajes", function()
        RegisterHook(AVISO, function(contexto, _, numero, _, _, objeto)
            U.intentar("recibir mensaje", function()
                local n = numero:get()
                local accion = acciones[math.floor(n / BASE)]
                if not accion then return end -- un aviso normal del juego: no es nuestro
                local o = objeto:get()
                accion(n % BASE, U.valido(o) and o or nil, contexto:get())
            end)
        end)
    end)
end

-- Del invitado al anfitrion: una orden y un texto corto. Unreal trae esta funcion para mandar
-- ordenes de consola al anfitrion; en el juego publicado llega, pero no hace nada con ella.
local PETICION = "/Script/Engine.PlayerController:ServerExecRPC"
local ordenes, escuchando = {}, false

function Correo.pedir(mando, orden, texto) mando:ServerExecRPC("coop " .. orden .. " " .. texto) end

-- accion(mando del invitado, texto). El texto viene de otra PC: hay que comprobarlo siempre.
function Correo.atender(orden, accion)
    assert(not ordenes[orden], "orden repetida")
    ordenes[orden] = accion
    if escuchando then return end
    escuchando = true
    U.intentar("enganchar peticiones", function()
        RegisterHook(PETICION, function(contexto, mensaje)
            U.intentar("atender peticion", function()
                local cual, texto = mensaje:get():ToString():match("^coop (%a+) (.*)$")
                if cual and ordenes[cual] then ordenes[cual](contexto:get(), texto) end
            end)
        end)
    end)
end

return Correo
