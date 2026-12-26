-- Replicacion de los objetos recogibles (suelo, equipo y armas).
--
-- Todas las clases recogibles heredan de estas dos. Si bReplicates se activa en la
-- base ANTES de que carguen las hijas, todas nacen replicadas, y en la PC del
-- invitado los objetos del mapa nacen ademas sin autoridad (el rol correcto).
local U = require("util")
local Config = require("config")

local Objetos = {}

Objetos.BASES = {
    { paquete = "/Game/Inventory/Items/BP_StaticMeshPickup",
      clase   = "/Game/Inventory/Items/BP_StaticMeshPickup.BP_StaticMeshPickup_C" },
    { paquete = "/Game/Inventory/Items/BP_SkeletalMeshPickup",
      clase   = "/Game/Inventory/Items/BP_SkeletalMeshPickup.BP_SkeletalMeshPickup_C" },
}

-- Cofres, taquillas, coches...: hay miles en el mapa y casi nunca cambian, pero el juego los
-- repasa 100 veces por segundo cada uno.
Objetos.CONTENEDOR = "/Game/Inventory/Containers/BP_LootContainer.BP_LootContainer_C"
local FRECUENCIA_CONTENEDOR = 5

local cuenta, clasesVistas

function Objetos.reiniciar()
    cuenta = { anfitrion = 0, invitadoOk = 0, invitadoSueltos = 0, clasesTarde = 0, contenedores = 0 }
    clasesVistas = {}
end
Objetos.reiniciar()

-- Devuelve true si ya estaba activada.
local function activarEnClase(clase)
    local cdo = clase:GetCDO()
    if not U.valido(cdo) then error("la clase no tiene objeto por defecto") end
    if cdo.bReplicates == true then return true end
    cdo.bReplicates = true
    if cdo.bReplicates ~= true then error("bReplicates no acepto el cambio") end
    return false
end

-- Unreal borra de memoria las clases que nadie usa y las recargaria sin el cambio.
-- La GameInstance vive toda la sesion, asi que se anclan ahi.
local function anclar(clase)
    local gi = FindFirstOf("GameInstance")
    if not U.valido(gi) then return false end
    local lista = gi.ReferencedObjects
    for i = 1, #lista do
        if lista[i] == clase then return true end
    end
    lista[#lista + 1] = clase
    return true
end

-- Solo desde el hilo del juego (LoadAsset lo exige).
function Objetos.prepararClases()
    for _, base in ipairs(Objetos.BASES) do
        U.intentar("preparar " .. base.paquete, function()
            local clase = U.buscar(base.clase)
            if not clase then
                LoadAsset(base.paquete)
                clase = U.buscar(base.clase)
            end
            if not clase then error("no se pudo cargar la clase") end
            if not activarEnClase(clase) then
                U.log("Replicacion activada en %s", base.clase)
            end
            U.intentar("anclar " .. base.paquete, function() anclar(clase) end)
        end)
    end
end

-- Se llama justo ANTES del BeginPlay de cada objeto recogible.
function Objetos.alNacer(actor, clase, ruta, modo)
    -- Red de seguridad: una clase que cargo antes que el mod no heredo el cambio.
    if not clasesVistas[ruta] then
        clasesVistas[ruta] = true
        U.intentar("activar clase", function()
            if not activarEnClase(clase) then
                cuenta.clasesTarde = cuenta.clasesTarde + 1
                U.detalle("Clase preparada tarde: %s", ruta)
            end
        end)
    end

    if modo == "anfitrion" then
        local ok = U.intentar("replicar objeto", function()
            actor:SetReplicates(true)
            actor:SetReplicateMovement(true)
        end)
        U.intentar("frecuencia de red", function()
            actor:SetNetUpdateFrequency(Config.FrecuenciaDeRed(ruta))
        end)
        if ok then cuenta.anfitrion = cuenta.anfitrion + 1 end
    elseif modo == "invitado" then
        -- Con autoridad en el invitado = copia suelta que el anfitrion no conoce.
        -- Solo se cuenta: borrarla a ciegas podria quitar algo que el juego usa.
        if actor:HasAuthority() then
            cuenta.invitadoSueltos = cuenta.invitadoSueltos + 1
            U.detalle("Objeto suelto en el invitado: %s", actor:GetFullName())
        else
            cuenta.invitadoOk = cuenta.invitadoOk + 1
        end
    end
end

function Objetos.alNacerContenedor(actor, _, _, modo)
    if modo ~= "anfitrion" then return end
    U.intentar("frecuencia del contenedor", function()
        actor:SetNetUpdateFrequency(FRECUENCIA_CONTENEDOR)
        cuenta.contenedores = cuenta.contenedores + 1
    end)
end

function Objetos.resumen()
    return string.format(
        "objetos: %d replicados y %d contenedores (anfitrion), %d recibidos y %d sueltos (invitado), %d clases preparadas tarde",
        cuenta.anfitrion, cuenta.contenedores, cuenta.invitadoOk, cuenta.invitadoSueltos, cuenta.clasesTarde)
end

function Objetos.cuenta() return cuenta end

return Objetos
