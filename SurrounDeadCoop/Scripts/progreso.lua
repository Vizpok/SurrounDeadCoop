-- Las habilidades y estadisticas del anfitrion, a salvo de las muertes de los demas.
--
-- El juego da por hecho que quien muere o reaparece es siempre el jugador 0. En una partida
-- abierta ese es el anfitrion: cuando muere un invitado, el que pierde sus habilidades y sus
-- estadisticas es el. Se apuntan a menudo y se reponen cuando el muerto era otro.
local Progreso = {}

Progreso.ESTADISTICAS = { "ZombieKills", "BossZombieKills", "AnimalKills", "HumanKills", "DaysSurvived",
    "DistanceTravelled", "InfestationsDestroyed" }
local HABILIDADES = { "FitnessStaminaMultiplier", "FitnessStaminaRegainMultiplier", "FitnessSwimmingMultiplier",
    "StrengthSpeedMultiplier" }
Progreso.HABILIDADES = HABILIDADES
for _, h in ipairs({ "Fitness", "Strength", "Toughness", "Sneaking", "FirstAid", "Reloading", "Marksmanship",
    "Thief", "Fishing", "Scavenging" }) do
    local actual = h == "Toughness" and "Toughess" or h -- el juego lo escribe asi
    for _, campo in ipairs({ "Current" .. actual .. "XP", "Max" .. h .. "XP", "Current" .. actual .. "Level",
        h .. "Percentage", h .. "Multiplier", h .. "MultiplierUsed?" }) do
        HABILIDADES[#HABILIDADES + 1] = campo
    end
end

local apuntado

function Progreso.reiniciar() apuntado = nil end

local function copiar(objeto, campos)
    local c = {}
    for _, n in ipairs(campos) do c[n] = objeto[n] end
    return c
end

function Progreso.apuntar(mando)
    apuntado = { mando = copiar(mando, Progreso.ESTADISTICAS), habilidades = copiar(mando.PassiveSkillsComponent, HABILIDADES) }
end

function Progreso.reponer(mando)
    if not apuntado then return end
    for n, v in pairs(apuntado.mando) do mando[n] = v end
    local h = mando.PassiveSkillsComponent
    for n, v in pairs(apuntado.habilidades) do h[n] = v end
end

return Progreso
