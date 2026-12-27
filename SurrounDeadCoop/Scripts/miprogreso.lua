-- El nivel, las habilidades, el arbol y las estadisticas del invitado, en SU PC.
--
-- En una partida ajena el juego se lo calcula aqui, pero no lo guarda: al volver a entrar
-- empezaba de cero. Se apunta aparte, uno por cada anfitrion; su partida individual no se toca.
-- Tampoco le pone el arbol de habilidades: sin el no puede gastar puntos, y guardarlo cierra el juego.
local U = require("util")
local Archivo = require("archivo")
local Progreso = require("progreso")

local MiProgreso = {}
MiProgreso.REVISION_MS = 15000
MiProgreso.REPETIR_MS = 2000
MiProgreso.ESPERA_MS = 6000 -- hasta 4 s despues de nacer, el juego aun pone a cero arbol y habilidades

local NIVEL = { "CurrentLevel", "CurrentMaxXP", "CurrentXP" }

local ruta, arbol
local fase   -- nil, "esperando", "listo" o "roto": roto no se guarda encima de lo que hay
local pendientes -- lo ultimo apuntado que aun no esta en el disco
local firma, sinEscribir, escrito = nil, 0, false
local CADA_CUANTAS = 4 -- revisiones entre escrituras si no ha cambiado nada importante

function MiProgreso.conectar(destino)
    local id = destino:gsub("[^%w]", "_")
    ruta, arbol = Archivo.CARPETA .. "CoopProgreso_" .. id .. ".txt", "CoopArbol_" .. id
    fase, pendientes, firma, sinEscribir, escrito = "esperando", nil, nil, 0, false
end

local function gs() return U.buscar("/Script/Engine.Default__GameplayStatics") end

local function poner(objeto, campos, datos, prefijo)
    for _, n in ipairs(campos) do
        local v = datos[prefijo .. n]
        if v ~= nil then objeto[n] = v end
    end
end

local function apuntar(objeto, campos, datos, prefijo)
    for _, n in ipairs(campos) do datos[prefijo .. n] = objeto[n] end
end

local PUNTOS = { "SkillPoints", "CurrentPoints" }

local function pintar(mando)
    mando.TechTreeComponent:PayCost(0) -- gratis: solo refresca la pantalla
    mando:BindPlayerRespawn()
    mando.PassiveSkillsComponent:ComponentLoaded()
end

-- El juego sabe cargar el arbol, pero solo si el mando tiene autoridad; en la PC de un invitado no
-- hace nada y no avisa. Se hace lo mismo que hace el: desbloquear, gratis, cada habilidad de la lista.
local function leerArbol()
    if not gs():DoesSaveGameExist(arbol, 0) then return {} end
    local s = gs():LoadGameFromSlot(arbol, 0)
    if not U.valido(s) then error("no se puede leer el arbol guardado") end
    local lista, habilidades = s.UnlockedTechnologies, {}
    for i = 1, #lista do
        if U.valido(lista[i]) then habilidades[#habilidades + 1] = lista[i] end
    end
    return habilidades
end

local function ponerArbol(a, cuerpo, habilidades)
    cuerpo:AssignSkillTree() -- nuevo y vacio
    if #habilidades == 0 then return end
    if not U.valido(a:GetAssignedTechTree()) then error("sin arbol de habilidades") end
    for _, h in ipairs(habilidades) do
        a:UnlockTechnology(h)
        if a:IsTechnologyUnlocked(h) ~= true then error("una habilidad no se desbloquea") end
    end
end

-- Cada personaje trae otra interfaz, que nace con "LVL: 1" y el arbol en blanco. Ponerle el arbol
-- borra lo desbloqueado: se guarda antes y se carga despues.
local function repintar(mando, cuerpo)
    local a = mando.TechTreeComponent
    local tenia = U.valido(a:GetAssignedTechTree())
    MiProgreso.guardar(mando, true)
    local puntos, habilidades = {}, tenia and leerArbol() or {}
    apuntar(a, PUNTOS, puntos, "a.")
    fase = "roto" -- si falla a medias, no se guarda un arbol vacio encima del bueno
    ponerArbol(a, cuerpo, habilidades)
    poner(a, PUNTOS, puntos, "a.")
    pintar(mando)
    fase = "listo"
end

-- Con cada personaje. Devuelve false si su interfaz aun no existe y hay que volver a llamar.
function MiProgreso.devolver(mando, cuerpo)
    if fase ~= "listo" and fase ~= "esperando" then return true end
    local ui = cuerpo.InGameUI
    if not U.valido(ui) or not U.valido(ui.JournalUI) then return false end
    if fase == "listo" then repintar(mando, cuerpo) return true end
    local datos = Archivo.leer(ruta)
    if not datos then
        fase = Archivo.hay(ruta) and "roto" or "listo"
        if fase == "roto" then U.aviso("No se puede leer tu progreso guardado: esta vez no se guardará.") end
        cuerpo:AssignSkillTree()
        return true
    end
    fase = "roto" -- si algo falla a medias, lo guardado sigue valiendo para la proxima
    local nivel, habilidades, a = mando.LevellingComponent, mando.PassiveSkillsComponent, mando.TechTreeComponent
    poner(nivel, NIVEL, datos, "n.")
    nivel.BufferXP = nivel.CurrentXP
    poner(habilidades, Progreso.HABILIDADES, datos, "h.")
    poner(mando, Progreso.ESTADISTICAS, datos, "e.")
    ponerArbol(a, cuerpo, leerArbol())
    poner(a, PUNTOS, datos, "a.")
    pintar(mando)
    fase = "listo"
    U.aviso("Has recuperado tu nivel y tus habilidades.")
    return true
end

-- Subir de nivel, los puntos y lo que da cada habilidad. La experiencia suelta cambia a cada paso.
local function loImportante(datos)
    local lista = {}
    for k, v in pairs(datos) do
        if k:find("^[nah]%.") and not k:find("XP$") and not k:find("Percentage$") then lista[#lista + 1] = k .. "=" .. tostring(v) end
    end
    table.sort(lista)
    return table.concat(lista, "\n")
end

local function escribir(datos)
    if not Archivo.escribir(ruta, datos) then error("no se pudo escribir el progreso") end
    pendientes, escrito = nil, true
end

-- Escribir para el juego unos milisegundos: al momento solo lo importante, y el resto cada minuto o
-- al terminar la partida. ya: sin esperar.
function MiProgreso.guardar(mando, ya)
    if fase ~= "listo" then return end
    local datos, a = {}, mando.TechTreeComponent
    apuntar(mando.LevellingComponent, NIVEL, datos, "n.")
    apuntar(mando.PassiveSkillsComponent, Progreso.HABILIDADES, datos, "h.")
    apuntar(mando, Progreso.ESTADISTICAS, datos, "e.")
    apuntar(a, PUNTOS, datos, "a.")
    pendientes, sinEscribir = datos, sinEscribir + 1
    local ahora = loImportante(datos)
    if not ya and ahora == firma and sinEscribir < CADA_CUANTAS then return end
    -- Sin arbol puesto, guardarlo cierra el juego de golpe, y eso no lo para ningun pcall.
    if U.valido(a:GetAssignedTechTree()) then a:SaveTechStateFromSlot(arbol, 0) end
    escribir(datos)
    firma, sinEscribir = ahora, 0
end

-- De vuelta en el menu, tambien si se ha ido el anfitrion: escribe lo que faltaba. Devuelve si su
-- progreso esta guardado.
function MiProgreso.cerrar()
    local estaba = fase == "listo"
    if estaba and pendientes then U.intentar("guardar tu progreso", function() escribir(pendientes) end) end
    fase = nil
    return estaba and escrito and pendientes == nil
end

return MiProgreso
