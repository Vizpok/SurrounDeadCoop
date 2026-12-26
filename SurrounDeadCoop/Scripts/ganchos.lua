-- Avisos cuando el juego ejecuta una de sus funciones, y acciones para un poco mas tarde.
--
-- Muchas clases (puertas, granadas, ventanas...) no estan en memoria hasta que hacen falta, y
-- UE4SS solo deja engancharse a lo que ya esta cargado: aqui se apuntan y se reintenta. Cada
-- PC engancha solo lo suyo, porque UE4SS repasa la lista entera en cada funcion del juego.
-- Nunca se engancha desde dentro de otro aviso: UE4SS estaria recorriendo esa misma lista.
local U = require("util")

local Ganchos = {}
Ganchos.REVISION_MS = 1000
Ganchos.ESPERAS_MS = 50

-- Una clase puede verse antes de que terminen de cargar sus funciones: entonces UE4SS falla y
-- hay que volver mas tarde. Los primeros intentos van seguidos y despues se espacian.
local SEGUIDOS, CADA = 5, 10
local rutas = {}   -- [ruta de la funcion] = { clase, acciones, modos, puesto, fallos }
local esperas = {} -- { ms, nombre, accion }

function Ganchos.reiniciar() esperas = {} end -- los avisos duran hasta que se cierra el juego

local function lanzar(r, contexto, ...)
    local objeto, parametros = contexto:get(), table.pack(...)
    local modo = U.modo(objeto)
    for _, a in ipairs(r.acciones) do
        if a.modo == modo then
            U.intentar(a.nombre, function() a.accion(objeto, table.unpack(parametros, 1, parametros.n)) end)
        end
    end
end

-- modo: "anfitrion" o "invitado". accion(objeto, parametros...) se llama DESPUES de la funcion
-- del juego; cada parametro se lee con :get(), y los que devuelve el juego se cambian con :set().
function Ganchos.poner(modo, clase, funcion, accion)
    local ruta = clase .. ":" .. funcion
    local r = rutas[ruta] or { clase = clase, acciones = {}, modos = {}, fallos = 0 }
    rutas[ruta] = r
    r.modos[modo] = true
    r.acciones[#r.acciones + 1] = { modo = modo, accion = accion, nombre = funcion .. " (" .. modo .. ")" }
end

function Ganchos.revisar(modo)
    for ruta, r in pairs(rutas) do
        local toca = r.modos[modo] and not r.puesto
        if toca and r.fallos >= SEGUIDOS then
            r.espera = (r.espera or CADA) - 1
            toca = r.espera <= 0
            if toca then r.espera = CADA end
        end
        if toca and U.buscar(r.clase) then
            r.puesto = U.intentar("enganchar " .. ruta, function()
                RegisterHook(ruta, function(contexto, ...)
                    local parametros = table.pack(...)
                    U.intentar("aviso de " .. ruta, function()
                        lanzar(r, contexto, table.unpack(parametros, 1, parametros.n))
                    end)
                end)
            end)
            if not r.puesto then r.fallos = r.fallos + 1 end
        end
    end
end

-- Fuera del aviso en curso, en cuanto el juego acabe lo que esta haciendo.
function Ganchos.fuera(nombre, accion)
    ExecuteInGameThread(function() U.intentar(nombre, accion) end)
end

function Ganchos.despues(ms, nombre, accion)
    esperas[#esperas + 1] = { ms = ms, nombre = nombre, accion = accion }
end

function Ganchos.pasarTiempo()
    if #esperas == 0 then return end
    local listas, quedan = {}, {}
    for _, e in ipairs(esperas) do
        e.ms = e.ms - Ganchos.ESPERAS_MS
        table.insert(e.ms <= 0 and listas or quedan, e)
    end
    esperas = quedan -- antes de ejecutar: una accion puede apuntar otra
    for _, e in ipairs(listas) do U.intentar(e.nombre, e.accion) end
end

function Ganchos.resumen()
    local puestos, faltan = 0, {}
    for ruta, r in pairs(rutas) do
        if r.puesto then puestos = puestos + 1 else faltan[#faltan + 1] = ruta:match("([%w_]+:.+)$") or ruta end
    end
    table.sort(faltan)
    return string.format("avisos del juego: %d puestos; sin poner (de la otra PC o aun sin cargar): %s",
        puestos, #faltan > 0 and table.concat(faltan, ", ") or "ninguno")
end

return Ganchos
