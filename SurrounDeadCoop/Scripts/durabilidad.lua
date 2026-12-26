-- Que los invitados puedan usar sus armas y herramientas.
--
-- El juego busca la durabilidad en una lista que solo existe en la PC del anfitrion. En la
-- del invitado no la encuentra y contesta 0, como si todo estuviera roto: "Item durability
-- too low", armas encasquilladas y golpes sin fuerza. El valor bueno esta en la casilla del
-- inventario, que el anfitrion si mantiene al dia.
local U = require("util")

local Durabilidad = {}
Durabilidad.CLASE = "/Game/JigSInventory/Jigsaw/Components/BP_JigComponent.BP_JigComponent_C"

local ENTERO = 100 -- si no aparece ni en el inventario: mejor usable que roto
local enganchado = false
local cuenta = { inventario = 0, supuestas = 0 }

local function enElInventario(componente, id)
    local contenedores = componente.LocalJSIContainers
    for i = 1, #contenedores do
        if U.valido(contenedores[i]) then
            local hallado = {}
            componente:FindItemInContainer(contenedores[i], id, hallado)
            if U.valido(hallado.Found) then return hallado.Found.Dur end
        end
    end
    return nil
end

local function alConsultar(componente, uid, durabilidad)
    if durabilidad:get() ~= 0 or U.modo(componente) ~= "invitado" then return end
    local g = uid:get()
    local id = { A = g.A, B = g.B, C = g.C, D = g.D }
    -- Quien apunta que objeto lleva cada uno es el anfitrion, y no lo cuenta: el juego pregunta
    -- aqui por un objeto "sin nombre". Solo pregunta despues de ver que lleva algo en la mano.
    local sinNombre = id.A == 0 and id.B == 0 and id.C == 0 and id.D == 0
    local valor
    if not sinNombre then
        U.intentar("leer durabilidad del inventario", function() valor = enElInventario(componente, id) end)
    end
    if valor then cuenta.inventario = cuenta.inventario + 1 else cuenta.supuestas = cuenta.supuestas + 1 end
    durabilidad:set(valor or ENTERO)
end

-- Cuando ya hay un personaje: antes la clase no esta cargada.
function Durabilidad.enganchar()
    if enganchado then return end
    enganchado = true
    U.intentar("enganchar durabilidad", function()
        RegisterHook(Durabilidad.CLASE .. ":GetDurability", function(contexto, uid, durabilidad)
            U.intentar("durabilidad", function() alConsultar(contexto:get(), uid, durabilidad) end)
        end)
    end)
end

function Durabilidad.resumen()
    return string.format("durabilidad: %d leidas del inventario, %d supuestas", cuenta.inventario, cuenta.supuestas)
end

return Durabilidad
