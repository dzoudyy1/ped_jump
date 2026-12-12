if not Config.Enabled then return end

local JUMP, CHAT = 22, 245
local DISABLE_PLAYER_VAULTING = 47 -- CPED_RESET_FLAG_DisablePlayerVaulting, platí jeden snímek.
local TRACE_FLAGS = 1 | 2 | 4 | 8 | 16 | 64 -- Mapa, vozidla, pedi, ragdolly, objekty, sklo.
local IGNORE_NO_COLLISION = 4
local GRAVITY = 9.81
local UP = vector3(0.0, 0.0, 1.0)
local JUMP_TASK = GetHashKey('SCRIPT_TASK_JUMP')
local CLIMB_TASK = GetHashKey('SCRIPT_TASK_CLIMB')
local current

local function log(message)
    if Config.Debug then print(('[ped_jump] %s'):format(message)) end
end

local function elapsed(start)
    return (GetGameTimer() - start) & 0xFFFFFFFF
end

local function flat(v)
    return vector3(v.x, v.y, 0.0)
end

local function modelKey(value)
    return (type(value) == 'number' and value or GetHashKey(value)) & 0xFFFFFFFF
end

assert(Config.FilterMode == 'whitelist' or Config.FilterMode == 'blacklist',
    '[ped_jump] FilterMode musí být whitelist nebo blacklist.')
assert(Config.CooldownMs >= 0 and Config.JumpHeight > 0 and Config.JumpForwardSpeed >= 0
    and Config.MaxClimbHeight > 0, '[ped_jump] Zkontroluj číselné hodnoty v config.lua.')

local models, physicsOnly, animations = {}, {}, {}
for _, value in ipairs(Config.Models) do models[modelKey(value)] = true end
for _, value in ipairs(Config.PhysicsOnlyModels) do physicsOnly[modelKey(value)] = true end
for model, clip in pairs(Config.ModelAnimations) do animations[modelKey(model)] = clip end
local filterEmpty = next(models) == nil

local function allowed(model)
    if filterEmpty then return true end
    return (models[modelKey(model)] == true) == (Config.FilterMode == 'whitelist')
end

local nativeChat = IsMpTextChatTyping or IsMultiplayerChatActive
local function uiOpen()
    return IsNuiFocused() or IsPauseMenuActive() or (nativeChat and nativeChat())
        or IsControlPressed(0, CHAT) or (Config.IsCustomUiOpen and Config.IsCustomUiOpen())
end

local function samePed(a)
    return PlayerPedId() == a.ped and DoesEntityExist(a.ped) and GetEntityModel(a.ped) == a.model
end

local deepWater
local function canAct(a)
    local p = a.ped
    return current == a and samePed(a) and not uiOpen() and IsPlayerControlOn(PlayerId())
        and not IsEntityDead(p) and not IsPedDeadOrDying(p, true)
        and not IsPedInAnyVehicle(p, true) and not IsPedGettingIntoAVehicle(p)
        and not IsPedRagdoll(p) and not IsPedGettingUp(p) and not IsPedCuffed(p)
        and not deepWater(p) and not IsPedSwimming(p) and not IsPedSwimmingUnderWater(p)
        and not IsEntityPositionFrozen(p) and not IsEntityAttached(p)
        and HasCollisionLoadedAroundEntity(p)
end

local function traversing(p)
    return IsPedJumping(p) or IsPedClimbing(p) or IsPedVaulting(p)
end

local function airborne(p)
    return IsEntityInAir(p) or IsPedFalling(p) or IsPedInParachuteFreeFall(p)
end

local function taskPending(ped, hash)
    local status = GetScriptTaskStatus(ped, hash)
    return status == 0 or status == 1 or status == 2 -- Čekající, prováděný nebo dočasně přerušený task.
end

local function canLaunch(a)
    return canAct(a) and not traversing(a.ped) and not airborne(a.ped)
        and not taskPending(a.ped, JUMP_TASK) and not taskPending(a.ped, CLIMB_TASK)
end

-- Nativní task nemá návratovou hodnotu. Zachytíme vzlet i během jediného snímku.
-- Animaci, která se teprve rozehrává, dáme čas. Aktivnímu tasku nepřidáváme impulz.
local function stillWaitingForTakeoff(a, startZ, window)
    local start = GetGameTimer()
    repeat
        if not canAct(a) or airborne(a.ped) then return false end
        local moving = traversing(a.ped)
        local z = GetEntityCoords(a.ped).z
        if z > startZ + 0.09 and (moving or GetEntityVelocity(a.ped).z > 0.9) then
            return false
        end
        local age = elapsed(start)
        if age >= window and not moving
            and not taskPending(a.ped, JUMP_TASK) and not taskPending(a.ped, CLIMB_TASK) then return true end
        if age >= window + 550 then
            log('Nativní task zůstává aktivní bez potvrzeného vzletu.')
            return false
        end
        Wait(0)
    until false
end

local function startProbe(ped, from, to, radius)
    if radius then
        return StartShapeTestCapsule(from.x, from.y, from.z, to.x, to.y, to.z,
            radius, TRACE_FLAGS, ped, IGNORE_NO_COLLISION)
    end
    return StartShapeTestLosProbe(from.x, from.y, from.z, to.x, to.y, to.z,
        TRACE_FLAGS, ped, IGNORE_NO_COLLISION)
end

-- 1 = čeká, 2 = hotovo, 0 = neplatný handle. Timeout se nikdy nepovažuje za volnou cestu.
local function readProbe(handle, start)
    start = start or GetGameTimer()
    while handle ~= 0 do
        local status, hit, point, normal, entity = GetShapeTestResult(handle)
        if status == 2 then
            return { hit = hit == true or hit == 1, point = point, normal = normal, entity = entity }
        end
        if status ~= 1 or elapsed(start) >= 160 then break end
        Wait(0)
    end
end

local function steadySurface(result)
    if not result or not result.hit then return false end
    local entity = result.entity
    return entity == 0 or (DoesEntityExist(entity) and not IsEntityAPed(entity)
        and GetEntitySpeed(entity) < 0.35)
end

local function walkable(result)
    return steadySurface(result) and result.normal.z >= 0.70
end

local function readScene(a)
    local p, origin = a.ped, GetEntityCoords(a.ped)
    local low, high = GetModelDimensions(a.model)
    local forward = flat(GetEntityForwardVector(p))
    if #forward < 0.1 then return end
    forward = forward / #forward
    local height = math.max(0.24, high.z - low.z)
    local groundReach = math.max(1.25, height, -low.z) + 0.45
    local ground = readProbe(startProbe(p, origin + UP * math.max(0.12, low.z + 0.15),
        origin - UP * groundReach))
    if not walkable(ground) then log('Sonda nenašla pevnou zem.') return end
    local feet = vector3(origin.x, origin.y, ground.point.z)
    if origin.z - feet.z > math.max(1.05, -low.z + 0.38, height * 0.82) then return end

    local s = {
        origin = origin, feet = feet, direction = forward, height = height,
        radius = math.min(height * 0.44, math.max(0.10, (high.x - low.x) * 0.49)),
        nose = math.max(0.14, high.y), tail = math.max(0.14, -low.y),
        runAhead = math.min(1.60, math.max(0.55, #flat(GetEntityVelocity(p)) * 0.23 + 0.20)),
    }
    -- Tři výšky zachytí obrubník, bednu i zábradlí s otevřeným spodkem.
    -- Testy odstartují společně, takže každý paprsek nepřidává snímek latence.
    local reach = s.nose + 0.85
    local handles = {}
    for i, z in ipairs({ 0.30, 0.74, 1.17 }) do
        local from = feet + UP * z
        handles[i] = startProbe(p, from, from + forward * reach, 0.19)
    end
    local complete, started = true, GetGameTimer()
    for _, handle in ipairs(handles) do
        local hit = readProbe(handle, started)
        if not hit then
            complete = false
        elseif hit.hit and hit.normal.z < 0.65 then
            local offset = hit.point - feet
            local distance = math.max(0.0, offset.x * forward.x + offset.y * forward.y)
            if not s.face or distance < s.distance then s.face, s.distance = hit, distance end
        end
    end
    if complete then return s end
end

local function fresh(a, s)
    if not s or not canLaunch(a) then return false end
    local dir = GetEntityForwardVector(a.ped)
    if dir.x * s.direction.x + dir.y * s.direction.y < 0.90 then return false end
    local delta = GetEntityCoords(a.ped) - s.origin
    local forward = delta.x * s.direction.x + delta.y * s.direction.y
    local side = delta.x * s.direction.y - delta.y * s.direction.x
    local limit = s.face and math.max(0.55, s.distance - s.nose + 0.10) or s.runAhead
    return forward >= -0.40 and forward <= limit and math.abs(side) <= 0.40 and math.abs(delta.z) <= 0.34
end

local function surfaceProbe(p, at, topZ, bottomZ)
    return startProbe(p, vector3(at.x, at.y, topZ), vector3(at.x, at.y, bottomZ))
end

local function findTop(p, s)
    local baseZ = s.feet.z
    local handles = {}
    for i, extra in ipairs({ 0.035, 0.14, 0.29 }) do
        local at = s.feet + s.direction * (s.distance + extra)
        handles[i] = surfaceProbe(p, at, baseZ + Config.MaxClimbHeight + 0.18, baseZ + 0.10)
    end
    local best, started = nil, GetGameTimer()
    for _, handle in ipairs(handles) do
        local hit = readProbe(handle, started)
        if walkable(hit) and hit.point.z >= baseZ + 0.16
            and hit.point.z <= baseZ + Config.MaxClimbHeight
            and (not best or hit.point.z > best.z) then best = hit.point end
    end
    return best
end

local function landingAt(p, s, top, distance)
    local at = s.feet + s.direction * distance
    local side = vector3(-s.direction.y, s.direction.x, 0.0) * (s.radius * 0.78)
    local footprint = { at, at - s.direction * (s.tail * 0.8), at + s.direction * (s.nose * 0.8),
        at + side, at - side }
    local handles = {}
    for i, pt in ipairs(footprint) do
        handles[i] = surfaceProbe(p, pt, top.z + 0.24, s.feet.z - 0.60)
    end
    local center, supported, started = nil, true, GetGameTimer()
    for i, handle in ipairs(handles) do
        local hit = readProbe(handle, started)
        if not walkable(hit) or hit.point.z > top.z + 0.12 then
            supported = false
        elseif i == 1 then
            center = hit.point
        elseif center and math.abs(hit.point.z - center.z) > 0.23 then
            supported = false
        end
    end
    if supported then return center end
end

-- Čas do průchodu cílovou výškou při sestupu. drop je rozdíl aktuální a cílové výšky.
local function descentTime(verticalSpeed, drop)
    local discriminant = verticalSpeed * verticalSpeed + 2.0 * GRAVITY * drop
    if discriminant <= 0.0 then return end
    return (verticalSpeed + math.sqrt(discriminant)) / GRAVITY
end

-- U úzké zídky musí nad hranu projít i zadní tlapky. Ověříme dopad ve vzdálenosti,
-- do které ped doletí, když mine celou překážku ještě před sestupem pod její výšku.
local function obstaclePlan(a, s)
    if not steadySurface(s.face) then return end
    local top = findTop(a.ped, s)
    if not top then return end
    local peakMargin = 0.55
    local clearance = 0.055
    local vz = math.sqrt(2.0 * GRAVITY * (peakMargin - clearance))
    for _, margin in ipairs({ 0.30, 0.85 }) do
        local distance = s.distance + s.tail + margin
        local landing = landingAt(a.ped, s, top, distance)
        if landing and landing.z < top.z - 0.15 then
            local toTop = descentTime(vz, clearance)
            local toGround = descentTime(vz, clearance + top.z - landing.z)
            local farther = landingAt(a.ped, s, top, distance * toGround / toTop + 0.10)
            if farther and math.abs(farther.z - landing.z) <= 0.15 then
                landing = farther
            else
                landing = nil
            end
        end
        if landing then return { top = top, landing = landing, rise = top.z - s.feet.z + peakMargin } end
    end
end

local function hasRoom(a, s, plan)
    local radius = s.radius
    local head = s.feet + UP * (s.height - radius + 0.04)
    local apex = head + UP * plan.rise
    local handles = { startProbe(a.ped, head, apex, radius) }
    if plan.landing then
        local across = flat(plan.landing - s.feet)
        local toe = vector3(s.feet.x, s.feet.y, plan.top.z + radius + 0.10)
        local endFeet = plan.landing + UP * (radius + 0.07)
        handles[2] = startProbe(a.ped, apex, apex + across, radius)
        handles[3] = startProbe(a.ped, toe, toe + across, radius)
        handles[4] = startProbe(a.ped, endFeet, plan.landing + UP * (s.height - radius + 0.10), radius)
        local body = toe + UP * (s.height * 0.48)
        handles[5] = startProbe(a.ped, body, body + across, radius)
    elseif not s.face and s.runAhead > 0.55 then
        -- Ve sprintu se hráč během asynchronních měření posune. Prověříme i pás před ním.
        local ahead = s.direction * s.runAhead
        local toe = s.feet + UP * (radius + 0.12)
        handles[2] = startProbe(a.ped, head, head + ahead, radius)
        handles[3] = startProbe(a.ped, apex, apex + ahead, radius)
        handles[4] = startProbe(a.ped, head + ahead, apex + ahead, radius)
        handles[5] = startProbe(a.ped, toe, toe + ahead, radius)
    end
    local clear, started = true, GetGameTimer()
    for _, handle in ipairs(handles) do
        local hit = readProbe(handle, started)
        if not hit or hit.hit then clear = false end
    end
    return clear
end

local dogs = {}
for model, family in pairs(Config.Dogs) do
    local hash = modelKey(model)
    dogs[hash] = family
    physicsOnly[hash] = true
end

-- Vlastní klipy mají lokální rotace DWX bez přesunu kořene.
local motionDict = 'dwx_k9_motion'
local function motion(model,name)
    if Config.DwxMotion ~= false and modelKey(model)==modelKey('dwxunit')
        and DoesAnimDictExist(motionDict) then
        return {dict=motionDict,clip=name,custom=true,dwx=true}
    end
end

local function customClip(model, name)
    local dict = Config.CustomDictionaries[dogs[modelKey(model)]]
    if dict and DoesAnimDictExist(dict) then return {dict = dict, clip = name, custom = true} end
end

local function requestClip(a)
    local clip = animations[modelKey(a.model)]
    local family = dogs[modelKey(a.model)]
    if family and clip ~= false then
        clip = motion(a.model,'k9_jump') or customClip(a.model, a.sprint and 'k9_sprint' or 'k9_jump')
            or clip or {dict = 'creatures@' .. family .. '@move', clip = 'gallop'}
    end
    if clip == nil then clip = Config.MovementAnimations[modelKey(GetPedMovementClipset(a.ped))] end
    if clip == nil and IsPedHuman(a.ped) then clip = Config.HumanAnimation end
    if clip and DoesAnimDictExist(clip.dict) then
        a.clip = clip
        RequestAnimDict(clip.dict)
    end
end

local function playClip(a)
    local clip = a.clip
    if not clip or a.clipTried or not HasAnimDictLoaded(clip.dict) then return end
    a.clipTried = true
    if GetAnimDuration(clip.dict, clip.clip) <= 0.0 then
        log(('Chybí klip %s / %s.'):format(clip.dict, clip.clip))
        return
    end
    -- AF_SECONDARY zachová řízení pohybu. Klip nezamyká osy ani nevypíná kolize.
    TaskPlayAnim(a.ped, clip.dict, clip.clip, 6.0, -4.0, 420, 32, 1.0, false, false, false)
    a.played = true
end

local function releaseClip(a)
    if not a.clip then return end
    if a.played and samePed(a) and IsEntityPlayingAnim(a.ped, a.clip.dict, a.clip.clip, 3) then
        StopAnimTask(a.ped, a.clip.dict, a.clip.clip, 4.0)
    end
    if not a.clip.dwx then RemoveAnimDict(a.clip.dict) end
    a.clip = nil
end

-- Typ 1 je jednorázový impulz. Nulový offset, světové osy, síla úměrná hmotnosti.
local function impulse(ped, delta)
    ApplyForceToEntity(ped, 1, delta.x, delta.y, delta.z, 0.0, 0.0, 0.0,
        0, false, false, true, false, true)
end

-- Až tlapky vystoupají nad hranu, dopočítáme vodorovnou rychlost do místa dopadu.
-- Vertikální rychlost už neměníme. Pes tak může začít i těsně před bednou.
local function crossEdge(a, s, plan)
    if a.keepSpeed and #flat(GetEntityVelocity(a.ped)) >= 5.5 then return end
    local landing = plan.landing
    local support = readProbe(surfaceProbe(a.ped, landing, landing.z + 0.25, landing.z - 0.25))
    if not canAct(a) or traversing(a.ped) or not steadySurface(s.face) or not walkable(support)
        or math.abs(support.point.z - landing.z) > 0.16 then return end
    local pos, vel = GetEntityCoords(a.ped), GetEntityVelocity(a.ped)
    local feetZ = s.feet.z + pos.z - s.origin.z
    if feetZ < plan.top.z + 0.035 then return end
    local seconds = descentTime(vel.z, feetZ - landing.z)
    if not seconds or seconds <= 0.10 then return end
    local target = flat(landing - pos) / seconds
    if #target > 5.5 then return end
    -- U rozběhnutého psa smí pomoc za hranou rychlost pouze doplnit.
    if a.keepSpeed then
        local existing = flat(vel)
        local along = existing.x * s.direction.x + existing.y * s.direction.y
        local needed = target.x * s.direction.x + target.y * s.direction.y
        if along >= needed or along < -0.1 then return end
        target = existing + s.direction * (needed - along)
    end
    impulse(a.ped, target - flat(vel))
    log('Přesun nad ověřený dopad.')
end

-- Zapamatujeme si pouze ověřený odraz na rovině. U přelézání rozhoduje každý objekt zvlášť.
local recentFlatModel, recentFlatTime
local function physicalJump(a, s, plan)
    local p, initial = a.ped, GetEntityVelocity(a.ped)
    local horizontal
    if plan.landing then
        horizontal = s.direction * 0.35
    elseif s.face then
        horizontal = vector3(0.0, 0.0, 0.0) -- Přelézání vypnuto, skok na místě.
    else
        local speed = Config.JumpForwardSpeed
        if #flat(initial) < 0.25 then speed = math.min(speed, 0.85) end
        local forwardSpeed = initial.x * s.direction.x + initial.y * s.direction.y
        horizontal = flat(initial) + s.direction * math.max(0.0, speed - forwardSpeed)
    end
    local takeoff = horizontal + UP * math.sqrt(2.0 * GRAVITY * plan.rise)
    local start, startPos = GetGameTimer(), GetEntityCoords(p)
    local rose, corrected, crossed = false, false, false
    playClip(a)
    impulse(p, takeoff - initial)
    log(plan.landing and 'Fyzikální odraz u překážky.' or 'Fyzikální odraz na místě / za pohybu.')

    while elapsed(start) < 1600 do
        Wait(0)
        if not canAct(a) or traversing(p) then return end
        local pos, vel = GetEntityCoords(p), GetEntityVelocity(p)
        local age = elapsed(start)
        local feetZ = s.feet.z + pos.z - s.origin.z
        if not rose and pos.z > startPos.z + 0.055 then
            rose = true
            if not s.face then recentFlatModel, recentFlatTime = a.model, start end
        end
        if age <= 190 then playClip(a) end

        if not rose and not corrected and age >= 85 and math.abs(vel.z) < 0.5 and not airborne(p) then
            -- Některé živé ped controllery první impulz utlumí. Jednou nastavíme
            -- absolutní cílovou rychlost, pouze pokud ped pořád stojí u místa odrazu.
            if age > 250 or not canLaunch(a) or #(pos - startPos) > 0.32 then return end
            SetEntityVelocity(p, takeoff.x, takeoff.y, takeoff.z)
            corrected = true
            log('Ped nepřijal impulz, jednorázově nastavena rychlost odrazu.')
        elseif plan.landing and not crossed and feetZ >= plan.top.z + 0.055 then
            crossed = true
            crossEdge(a, s, plan)
        end
        if not rose and age > 330 then log('Model nepotvrdil vzlet.') return end
        if rose and age > 130 and not airborne(p) and math.abs(vel.z) < 0.5 then return end
    end
end

-- Celotělový klip má běžet přes vrchol oblouku. Rychlostí přizpůsobíme
-- jeden cyklus cvalu délce letu. Přerušený klip obnovíme nejvýše jednou.
local function startDogClip(a)
    if a.clip and a.clip.dwx and HasAnimDictLoaded(a.clip.dict)
        and GetAnimDuration(a.clip.dict,a.clip.clip)<=0 then
        RemoveAnimDict(a.clip.dict)
        a.dwxFallback=true; a.clip={dict='creatures@rottweiler@move',clip='gallop'}
        RequestAnimDict(a.clip.dict)
    end
    local clip = a.clip
    if not clip or not HasAnimDictLoaded(clip.dict) then return false end
    local duration = GetAnimDuration(clip.dict, clip.clip)
    if duration <= 0.0 then return false end
    TaskPlayAnim(a.ped, clip.dict, clip.clip, 7.0, -5.0, a.animationMs, clip.dwx and 40 or 33, 1.0, false, false, false)
    a.played = true
    a.clipSpeed = math.max(0.35, math.min(1.25, duration / a.flightTime))
    return true
end

local function checkDogClip(a, t)
    if not a.played then return end
    local clip = a.clip
    if IsEntityPlayingAnim(a.ped, clip.dict, clip.clip, 3) then
        if clip.dwx then
            -- Přeskočíme přípravnou fázi, fyzika už zvedla psa ze země.
            local platform = clip.clip=='k9_platform'
            local first,last,total = platform and 21 or 16,platform and 47 or 40,platform and 75 or 67
            local u = math.min(1.0,t/a.flightTime)
            SetEntityAnimSpeed(a.ped,clip.dict,clip.clip,0.0)
            SetEntityAnimCurrentTime(a.ped,clip.dict,clip.clip,(first+(last-first)*u)/total)
            if not a.confirmed then log('DWX '..clip.clip) end
            a.confirmed=true
        elseif not a.confirmed then
            SetEntityAnimSpeed(a.ped, clip.dict, clip.clip, a.clipSpeed)
            a.confirmed = true
            log('K9: GTA potvrdilo přehrávání ' .. clip.dict .. ' / ' .. clip.clip)
        end
    elseif t > 0.08 and t < a.flightTime * 0.65 and not a.retried then
        a.retried, a.confirmed = true, false
        startDogClip(a)
    end
end

local landingGuard
local stopped = false

local function restoreRagdoll()
    local guard = landingGuard
    landingGuard = nil
    if guard and guard.changed and DoesEntityExist(guard.ped) and GetEntityModel(guard.ped) == guard.model then
        SetPedCanRagdoll(guard.ped, true)
    end
end

local function protect(p, water)
    if not water and not Config.ProtectLanding then return end
    if landingGuard and landingGuard.ped ~= p then restoreRagdoll() end
    if not landingGuard then
        landingGuard = { ped = p, model = GetEntityModel(p), changed = CanPedRagdoll(p) }
    end
    if CanPedRagdoll(p) then SetPedCanRagdoll(p, false) end
    landingGuard.lastAir = GetGameTimer()
end

-- Ve vodě přenecháme ovládání GTA, pokud má ped funkční plavání.
local swim, swimmer = Config.Swim, nil
local forced = {}
for _, name in ipairs(swim.ForceSurface) do forced[modelKey(name)] = true end

local function releaseWater()
    local s = swimmer
    swimmer = nil
    if s and DoesEntityExist(s.ped) and GetEntityModel(s.ped) == s.model then
        for flag, value in pairs(s.restore) do SetPedConfigFlag(s.ped, flag, value) end
    end
end

deepWater = function(p)
    return swim.Enabled and IsEntityInWater(p) and GetEntitySubmergedLevel(p) >=
        (swimmer and swimmer.ped == p and swimmer.active and swim.ExitDepth or swim.Depth)
end

local function updateWater(p, model)
    if not swim.Enabled then return end
    if swimmer and not samePed(swimmer) then releaseWater() end
    if not model or not allowed(model) or IsEntityDead(p) or IsPedInAnyVehicle(p,true)
        or IsEntityAttached(p) or IsEntityPositionFrozen(p) then
        if swimmer then releaseWater() end
        return
    end
    if not swimmer then
        local key = modelKey(model)
        swimmer = {ped=p, model=model, restore={}, force=forced[key] or dogs[key],
            assist=forced[key] or dogs[key] or not IsPedHuman(p) or GetPedConfigFlag(p,5,true)}
    end
    local s = swimmer
    if not s.assist then return end
    -- Příznak 5 musí být vypnutý už před vstupem do vody.
    if GetPedConfigFlag(p,5,true) then
        s.restore[5] = true
        SetPedConfigFlag(p,5,false)
    end
    if not IsEntityInWater(p) then
        if s.restore[3] then SetPedConfigFlag(p,3,true); s.restore[3]=nil end
        s.active, s.offset = false, nil
        return 80
    end
    if GetPedConfigFlag(p,3,true) then
        s.restore[3] = true
        SetPedConfigFlag(p,3,false)
    end
    local depth = GetEntitySubmergedLevel(p)
    s.active = depth >= (s.active and swim.ExitDepth or swim.Depth)
    if not s.active or IsPedRagdoll(p) or IsPedGettingUp(p) or IsPedGettingIntoAVehicle(p)
        or IsPedClimbing(p) or IsPedVaulting(p) or not HasCollisionLoadedAroundEntity(p)
        or (not s.force and (IsPedSwimming(p) or IsPedSwimmingUnderWater(p))) then return 40 end

    -- Tlumený vztlak podle skutečného ponoření modelu, bez teleportování.
    local v = GetEntityVelocity(p)
    local dt = math.min(GetFrameTime(), 0.06)
    -- U nestandardní kostry použijeme podíl ponoření jako zálohu.
    local errorZ = (depth - swim.Target) * 0.85
    if not s.head then s.head = GetPedBoneIndex(p, 31086) end
    if s.head > 0 then
        local head = GetWorldPositionOfEntityBone(p, s.head)
        local found, surface = GetWaterHeight(head.x, head.y, head.z + 1.0)
        if found then
            local offset = surface + swim.HeadAboveWater - head.z
            s.offset = (s.offset or offset) + (offset - (s.offset or offset)) * (1-math.exp(-14*dt))
            errorZ = s.offset
        end
    end
    local vz = v.z + (9.81 + 55.0 * errorZ - 12.0 * v.z) * dt
    local vx, vy = v.x, v.y
    if not uiOpen() and IsPlayerControlOn(PlayerId()) and not IsPedCuffed(p) then
        local x, y = GetControlNormal(0,30), -GetControlNormal(0,31)
        local magnitude = math.sqrt(x*x+y*y)
        local yaw = math.rad(GetGameplayCamRot(2).z)
        local speed = swim.Speed / math.max(1,magnitude)
        local dx = (x*math.cos(yaw)-y*math.sin(yaw))*speed
        local dy = (x*math.sin(yaw)+y*math.cos(yaw))*speed
        local blend = 1-math.exp(-7*dt)
        vx,vy = vx+(dx-vx)*blend, vy+(dy-vy)*blend
        if magnitude > 0.1 then
            local h = GetEntityHeading(p)
            local turn = (math.deg(math.atan(-dx,dy))-h+180)%360-180
            SetEntityHeading(p,h+turn*blend)
        end
    end
    SetEntityVelocity(p,vx,vy,math.max(-2.0,math.min(2.0,vz)))
    return 0
end

-- Příznak 164 nastavíme před hranou. Neomezuje ostatní příčiny ragdollu.
local fallOwner, pose
local function clearPose()
    if not pose then return end
    if pose.played and samePed(pose) then
        StopAnimTask(pose.ped, pose.dict, pose.clip, 8.0)
    end
    if pose.dict~=motionDict then RemoveAnimDict(pose.dict) end
    pose = nil
end

local function clearFallOwner()
    clearPose()
    local o = fallOwner
    fallOwner = nil
    if o and o.changed and DoesEntityExist(o.ped) and GetEntityModel(o.ped)==o.model then
        SetPedConfigFlag(o.ped,164,false)
    end
end

-- Dokončit tlumení dopadu, bez přepisování polohy nebo fyziky hráče.
local function finishLanding(p,name,start)
    local first,count=47,75
    if name=='k9_jump' then first,count=40,67 end
    if name=='k9_drop' then first=45 end
    local u=math.min(1.0,elapsed(start)/220)
    SetEntityAnimSpeed(p,motionDict,name,0.0)
    SetEntityAnimCurrentTime(p,motionDict,name,(first+u*(count-first))/count)
    return u>=1.0
end

local function guardFall(p, model, family)
    if fallOwner and not samePed(fallOwner) then clearFallOwner() end
    if not family or not Config.ProtectLanding or IsEntityDead(p)
        or IsPedInAnyVehicle(p,true) or IsEntityAttached(p) or IsEntityPositionFrozen(p) then
        clearFallOwner()
        return
    end
    if not fallOwner then
        fallOwner = {ped=p,model=model,changed=not GetPedConfigFlag(p,164,true)}
        if fallOwner.changed then SetPedConfigFlag(p,164,true) end
    end
    if pose and pose.dict==motionDict and pose.played and not airborne(p)
        and not (current and current.busy) and not IsEntityInWater(p) and not IsPedRagdoll(p)
        and not IsPedSwimming(p) and not traversing(p) and IsEntityPlayingAnim(p,pose.dict,pose.clip,3) then
        pose.landed=pose.landed or GetGameTimer()
        if not finishLanding(p,pose.clip,pose.landed) then return 0 end
    end
    if not airborne(p) or IsEntityInWater(p) or IsPedSwimming(p) or IsPedSwimmingUnderWater(p)
        or IsPedRagdoll(p) or traversing(p) then
        clearPose()
        return
    end
    -- Reset flag 217 platí jeden snímek. Na zemi neběží smyčka po snímcích.
    SetPedResetFlag(p,217,true)
    if (current and current.busy) or GetEntityVelocity(p).z > -1.0 then
        clearPose()
        return 0
    end
    if not pose then
        local drop = motion(model,'k9_drop')
        local dict = drop and drop.dict or 'creatures@' .. family .. '@move'
        if not DoesAnimDictExist(dict) then return 0 end
        pose = {ped=p,model=model,dict=dict,clip=drop and drop.clip or "gallop",start=GetGameTimer()}
        RequestAnimDict(dict)
    end
    local d, name = pose.dict, pose.clip
    local ms=elapsed(pose.start)
    if ms<32 then return 0 end
    if not HasAnimDictLoaded(d) or not pose.valid and GetAnimDuration(d,name)<=0 then
        if d==motionDict and ms>160 then
            RemoveAnimDict(d)
            pose.dict,pose.clip,pose.valid='creatures@' .. family .. '@move','gallop',false
            RequestAnimDict(pose.dict)
        end
        return 0
    end
    pose.valid=true
    if IsEntityPlayingAnim(p,d,name,3) and pose.played then
        SetEntityAnimSpeed(p,d,name,0.0)
        local phase = 0.42
        if d==motionDict then
            phase=(23+22*math.min(1,ms/430))/75
        end
        SetEntityAnimCurrentTime(p,d,name,phase)
    elseif not pose.played or elapsed(pose.played)>250 then
        TaskPlayAnim(p,d,name,12.0,-8.0,2500,41,0.0,false,false,false)
        pose.played=GetGameTimer()
    end
    return 0
end

local function watchDrop()
    if stopped then return end
    local p = PlayerPedId()
    local model = DoesEntityExist(p) and GetEntityModel(p)
    local dog = model and dogs[modelKey(model)] and allowed(model)
    if dog and not HasAnimDictLoaded(motionDict) and motion(model,'k9_jump') then
        RequestAnimDict(motionDict)
    end
    if landingGuard and not samePed(landingGuard) then restoreRagdoll() end
    local fallDelay = guardFall(p,model,dog and dogs[modelKey(model)])
    local waterDelay = updateWater(p, model)
    local wet = swimmer and swimmer.assist and IsEntityInWater(p)
    local delay = dog and 65 or 400
    -- Společná ochrana při pádu i ve vodě bez přerušení při dopadu.
    if not model or IsEntityDead(p) or IsPedInAnyVehicle(p,true) or IsEntityAttached(p)
        or (not dog and IsPedInParachuteFreeFall(p)) then
        restoreRagdoll()
    elseif wet and swim.ProtectRagdoll then
        protect(p, true)
        delay = 16
    elseif dog and airborne(p) then
        protect(p)
        delay = 16
    elseif landingGuard then
        if elapsed(landingGuard.lastAir) >= Config.LandingGraceMs then restoreRagdoll() end
        delay = 40
    end
    SetTimeout(math.min(delay, waterDelay or delay, fallDelay or delay), watchDrop)
end
SetTimeout(0, watchDrop)

-- K9: zamítnutá hrana ruší pouze přelézání. Běžný odraz má vlastní kontrolu stropu.
-- Na dopadu vracíme pouze rychlost rozběhu, nikdy sprintový příplatek.
local function resumeRun(a, travel, speed, landed)
    local p, start = a.ped, GetGameTimer()
    local function moving()
        if not canAct(a) or airborne(p) or traversing(p) or IsEntityInWater(p) then return false end
        local f = GetEntityForwardVector(p)
        return f.x*travel.x + f.y*travel.y > 0.85 and GetControlNormal(0,31) < -0.35
    end
    while elapsed(start) < 150 and moving() do
        local pos = GetEntityCoords(p)
        local wall = readProbe(startProbe(p,pos,pos+travel*(0.65+speed*0.06),0.12))
        if not wall or wall.hit or not moving() or elapsed(start)>=150 then break end
        if landed then finishLanding(p,a.clip.clip,landed) end
        local v = GetEntityVelocity(p)
        local along = v.x*travel.x + v.y*travel.y
        if along < -0.1 then break end
        if #flat(v) < speed-0.05 then
            local side = flat(v)-travel*along
            local target = math.sqrt(math.max(0.0,speed*speed-#side*#side))
            local out = side+travel*target
            SetEntityVelocity(p,out.x,out.y,v.z)
        end
        Wait(0)
    end
end

local function dogJump(a)
    clearPose()
    local p = a.ped
    local runSpeed = #a.entryVelocity
    local ratio = (runSpeed - Config.RunStart) / math.max(0.1, Config.FullSprint - Config.RunStart)
    ratio = math.max(0.0, math.min(1.0, ratio))
    a.sprint = a.shift or ratio > 0.35
    local family = dogs[modelKey(a.model)]
    local large = family == 'rottweiler' or family == 'retriever'
    local base = large and (Config.LargeJumpHeight or 1.10) or Config.JumpHeight
    local maxHeight = large and (Config.LargeSprintHeight or 1.65) or Config.SprintHeight
    local boost = large and (Config.LargeSprintBoost or 1.65) or Config.SprintBoost
    local runHeight = a.shift and maxHeight or base + (maxHeight-base)*ratio
    requestClip(a)
    local requested = GetGameTimer()
    while not a.shift and a.clip and not a.clip.dwx and not HasAnimDictLoaded(a.clip.dict) and elapsed(requested) < 350 do
        Wait(0)
        if not canLaunch(a) then return end
    end
    local scene = Config.AllowClimb and readScene(a) or nil
    local plan
    if scene and scene.face and fresh(a, scene) then
        local candidate = obstaclePlan(a, scene)
        if candidate and hasRoom(a, scene, candidate) and fresh(a, scene) then plan = candidate end
    end
    if not canLaunch(a) then return end
    local origin = GetEntityCoords(p)
    local low, high = GetModelDimensions(a.model)
    local radius = math.min(0.23, math.max(0.09, (high.x - low.x) * 0.4))
    local head = origin + UP * math.max(radius, high.z - radius + 0.02)
    local rise = plan and math.max(plan.rise,runHeight) or runHeight
    local ceiling = readProbe(startProbe(p, head, head + UP * rise, radius))
    if not canLaunch(a) then return end
    if ceiling and ceiling.hit then
        log('K9: nad hlavou je překážka.')
        return
    end
    if plan and not fresh(a, scene) then plan = nil; rise = runHeight end
    if a.clip and a.clip.dwx and plan and plan.landing.z-scene.feet.z>0.22 then
        a.clip.clip='k9_platform'
    end
    local start = GetEntityCoords(p)
    local initial = GetEntityVelocity(p)
    local speed = math.sqrt(2.0 * GRAVITY * rise)
    local forward = flat(GetEntityForwardVector(p))
    local horizontal = flat(initial)
    if runSpeed > #horizontal and not HasEntityCollidedWithAnything(p)
        and a.entryVelocity.x * forward.x + a.entryVelocity.y * forward.y > 0.0 then
        horizontal = a.entryVelocity
    end
    if #horizontal < 0.25 then
        horizontal = forward * math.min(0.85, Config.JumpForwardSpeed)
    end
    if a.shift then
        -- Stejné složky X/Y (v součtu v rovině) a Z, rychlejší běh nebrzdíme.
        local direction = forward / math.max(#forward,0.001)
        local entry = a.entryVelocity.x*direction.x+a.entryVelocity.y*direction.y
        if entry > 0.5*runSpeed and runSpeed > 0.25 then direction = a.entryVelocity/runSpeed end
        local target = math.max(speed, math.max(runSpeed,#horizontal) + boost*ratio)
        horizontal = direction*target
    elseif (not plan or large) and ratio > 0.0 and #horizontal > 0.25 then
        horizontal = horizontal + horizontal / #horizontal * (boost * ratio)
    end
    log(('K9: rozběh %.2f m/s, výška %.2f m, vodorovně %.2f m/s'):format(runSpeed, rise, #horizontal))
    a.keepSpeed = a.shift or runSpeed > 0.25
    local travel = horizontal / math.max(#horizontal, 0.001)
    local maintain = a.keepSpeed
    local cruising = #horizontal
    local flew = false
    protect(p)
    local apexTime = speed / GRAVITY
    local landingHeight = plan and (plan.landing.z - scene.feet.z) or 0.0
    a.flightTime = descentTime(speed, -landingHeight) or 2.0 * apexTime
    a.animationMs = math.floor(a.flightTime * 1000 + 400)
    if not a.shift and not (a.clip and a.clip.dwx) and not startDogClip(a) then log('K9: klip není dostupný.') end
    local started = GetGameTimer()
    local peak, assisted, crossed = 0.0, false, false
    local assistStart, assistZ, lastTime
    if a.shift then
        -- V obou osách ve stejném snímku. Nepřičítat další impulz.
        SetEntityVelocity(p,horizontal.x,horizontal.y,speed)
    else
        impulse(p, horizontal + UP * speed - GetEntityVelocity(p))
    end
    while elapsed(started) < 1800 do
        Wait(0)
        if not canAct(a) or traversing(p) then break end
        local pos = GetEntityCoords(p)
        local dz = pos.z - start.z
        local t = elapsed(started) / 1000.0
        local vel = GetEntityVelocity(p)
        peak = math.max(peak, dz)
        -- Odraz končí při přechodu do sestupu. Při pádu nepouštět cval.
        if a.clip and a.clip.dwx then
            if not a.played and airborne(p) then
                if not HasAnimDictLoaded(a.clip.dict) and t>0.16 then
                    RemoveAnimDict(a.clip.dict)
                    a.dwxFallback=true; a.clip={dict='creatures@rottweiler@move',clip='gallop'}
                    RequestAnimDict(a.clip.dict)
                end
                startDogClip(a)
                vel=GetEntityVelocity(p)
            else
                checkDogClip(a,t)
            end
        elseif vel.z < -0.15 and t > 0.08 then
            releaseClip(a)
        elseif (a.shift or a.dwxFallback) and a.clip and not a.played and t>=0.045 and t<apexTime*0.6
            and airborne(p) and HasAnimDictLoaded(a.clip.dict) then
            startDogClip(a)
            vel = GetEntityVelocity(p)
        elseif a.clip then
            checkDogClip(a, t)
        end
        local air = airborne(p)
        if air then flew = true end
        if maintain and (air or (a.shift and not flew and t<0.10)) then
            local facing = GetEntityForwardVector(p)
            local along = vel.x*travel.x+vel.y*travel.y
            if facing.x*travel.x+facing.y*travel.y < 0.75 or along < -0.1
                or (HasEntityCollidedWithAnything(p) and along < cruising*0.5 and (not a.shift or t>0.08)) then
                maintain = false
            elseif t <= a.flightTime+0.12 and #flat(vel)<cruising-0.05 then
                local side = flat(vel)-travel*along
                local corrected = side + travel*math.sqrt(math.max(0.0,cruising^2-(#side)^2))
                SetEntityVelocity(p,corrected.x,corrected.y,vel.z)
            end
        elseif flew and not air and t>0.12 and math.abs(vel.z)<0.5 then
            local landed = a.clip and a.clip.dwx and a.played and GetGameTimer()
            if not landed then releaseClip(a) end
            if maintain and runSpeed>=Config.RunStart then resumeRun(a,travel,runSpeed,landed) end
            if landed then
                while canAct(a) and not airborne(p) and not IsEntityInWater(p)
                    and IsEntityPlayingAnim(p,motionDict,a.clip.clip,3)
                    and not finishLanding(p,a.clip.clip,landed) do Wait(0) end
            end
            break
        end
        if dz < -0.10 or dz > rise + 0.45 then break end

        -- Pokud pohybový systém pohltí impuls, začneme oblouk v právě naměřené
        -- poloze. V průběhu výstupu nečekáme na další asynchronní měření.
        if not assisted and t >= 0.04 and t < apexTime * 0.7 and vel.z < 0.55
            and vel.z > -1.0 and dz < 0.5 * rise and not crossed then
            assisted = true
            assistStart, assistZ, lastTime = t, dz, t
            local retry = maintain and horizontal or flat(vel)
            SetEntityVelocity(p, retry.x, retry.y, speed)
        end
        if assisted and ceiling and not crossed then
            local u = (t - assistStart) / apexTime
            if u > 0.0 and u < 1.0 then
                local goal = assistZ + (rise - assistZ) * u * (2.0 - u)
                local dt = math.min(t - lastTime, 0.05)
                local lift = math.min(goal - dz, speed * dt)
                -- Zachováme XY, úlohy i IK. Gravitační sestup necháme na GTA.
                if lift > 0.002 and vel.z < 0.55 and vel.z > -1.5 then
                    SetEntityCoordsNoOffset(p, pos.x, pos.y, pos.z + lift, true, true, false)
                end
            end
            lastTime = t
        end
        if plan and not crossed and pos.z - scene.origin.z + scene.feet.z > plan.top.z + 0.055 then
            crossed = true
            crossEdge(a, scene, plan)
        end
        if t > (assistStart or 0.0) + apexTime + 0.10 and not airborne(p) and math.abs(vel.z) < 0.5 then break end
    end
    if not a.confirmed then log('K9: GTA nepotvrdilo animaci.') end
    log(('K9: naměřená výška %.2f m, asistence=%s'):format(peak, tostring(assisted)))
end

local function perform(a, letGameStart)
    if a.physicsOnly and dogs[modelKey(a.model)] then return dogJump(a) end
    if letGameStart and not stillWaitingForTakeoff(a, a.startZ, 65) then
        log('Vstup převzalo GTA nebo se změnil stav hráče.')
        return
    end
    if not canLaunch(a) then return end
    local s = readScene(a)
    if not fresh(a, s) then log('Odraz zrušen: povrch, pohyb nebo stav hráče.') return end
    requestClip(a) -- Streamování běží během nativního pokusu, nikdy nezdržuje samotný odraz.
    local useClimb = Config.AllowClimb and s.face ~= nil
    local knownFlat = not s.face and recentFlatModel == a.model and elapsed(recentFlatTime) < 30000
    if not a.physicsOnly and not knownFlat then
        if useClimb then
            TaskClimb(a.ped, true)
            log('Pokus o TaskClimb.')
        else
            -- TASK_JUMP: Lua wrapper na části buildů deklaruje jen dva argumenty.
            -- Plná signatura nastaví oba přepínače superskoku výslovně na false.
            Citizen.InvokeNative(0x0AE4086104E067B1, a.ped, true, false, false)
            log('Pokus o TaskJump.')
        end
        if not stillWaitingForTakeoff(a, s.origin.z, useClimb and 300 or 210) then return end
        -- Při rozběhu se za dobu nativního pokusu může překážka nebo hráč posunout.
        s = readScene(a)
        if not fresh(a, s) then log('Odraz zrušen: povrch, pohyb nebo stav hráče.') return end
    end
    local plan = { rise = Config.JumpHeight }
    if Config.AllowClimb and s.face then plan = obstaclePlan(a, s) end
    if not plan or not hasRoom(a, s, plan) or not fresh(a, s) then
        log('Chybí použitelná hrana, dopad nebo prostor pro odraz.')
        return
    end
    physicalJump(a, s, plan)
end

local function maskJump(a)
    DisableControlAction(0, JUMP, true)
    if not Config.AllowClimb then SetPedResetFlag(a.ped, DISABLE_PLAYER_VAULTING, true) end
end

-- INPUT_JUMP se musí blokovat po snímcích pouze při akci, během cooldownu nebo při držení.
-- V klidu neběží žádné vlákno. Uvolnění kontrolujeme také kvůli ztrátě focusu.
local function guardInput(a, letGameStart)
    if not letGameStart then maskJump(a) end
    CreateThread(function()
        while current == a and samePed(a) and not IsPedInAnyVehicle(a.ped, true) do
            if deepWater(a.ped) or IsPedSwimming(a.ped) or IsPedSwimmingUnderWater(a.ped) then break end
            local firstFrame = GetFrameCount() == a.frame
            local held = a.held and (IsControlPressed(0, JUMP) or IsDisabledControlPressed(0, JUMP))
            if not firstFrame and not a.busy and elapsed(a.start) >= a.cooldown and not held then break end
            if not letGameStart or not firstFrame then maskJump(a) end
            Wait(0)
        end
        if current == a then current = nil end
    end)
end

local function jumpPressed()
    log('K9 v1.8.0: přijat požadavek na skok.')
    local p = PlayerPedId()
    if not DoesEntityExist(p) or IsPedInAnyVehicle(p, true) then return end
    local model = GetEntityModel(p)
    if not allowed(model) then return end
    if deepWater(p) or IsPedSwimming(p) or IsPedSwimmingUnderWater(p) then return end
    local old = current
    if old and samePed(old) and (old.busy or elapsed(old.start) < old.cooldown or old.held) then
        old.held = true
        maskJump(old)
        return
    end
    if old then releaseClip(old) end
    local a = { ped = p, model = model, start = GetGameTimer(), frame = GetFrameCount(),
        cooldown = Config.CooldownMs, physicsOnly = physicsOnly[modelKey(model)], held = true, busy = false }
    current = a
    if not canLaunch(a) then
        -- GTA může odraz spustit ještě před callbackem. I tak dodržíme jeho cooldown.
        if not traversing(p) then a.cooldown = 0 end
        guardInput(a, false)
        log('Vstup zablokoval stav hráče nebo rozhraní.')
        return
    end
    a.shift = IsControlPressed(0,21) or IsDisabledControlPressed(0,21)
    a.entryVelocity = flat(GetEntityVelocity(p))
    a.busy, a.startZ = true, GetEntityCoords(p).z
    -- První snímek patří standardnímu ovládání GTA, včetně původní volby vault/climb.
    local letGameStart = not a.physicsOnly and Config.AllowClimb and IsControlEnabled(0, JUMP)
    guardInput(a, letGameStart)
    CreateThread(function()
        local ok, err = xpcall(perform, debug.traceback, a, letGameStart)
        releaseClip(a)
        a.busy = false
        if not ok then print(('[ped_jump] %s'):format(err)) end
    end)
end

RegisterCommand('+ped_jump_action', jumpPressed, false)
RegisterCommand('k9test', function()
    local p = PlayerPedId()
    print(('[ped_jump] model=%s visible=%s alpha=%s control=%s frozen=%s collision=%s ui=%s air=%s task=%s'):format(
        GetEntityModel(p), tostring(IsEntityVisible(p)), GetEntityAlpha(p), tostring(IsPlayerControlOn(PlayerId())),
        tostring(IsEntityPositionFrozen(p)), tostring(HasCollisionLoadedAroundEntity(p)), tostring(uiOpen() or false),
        tostring(airborne(p)), tostring(traversing(p) or taskPending(p, JUMP_TASK) or taskPending(p, CLIMB_TASK))))
    jumpPressed()
    if current then current.held = false end
end, false)

RegisterCommand('-ped_jump_action', function()
    if current then current.held = false end
end, false)

RegisterKeyMapping('+ped_jump_action', 'Ped Jump – skok / překonání překážky', 'keyboard', 'SPACE')

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    stopped = true
    if HasAnimDictLoaded(motionDict) then RemoveAnimDict(motionDict) end
    clearFallOwner()
    releaseWater()
    restoreRagdoll()
    if current then
        releaseClip(current)
        current = nil
    end
end)
