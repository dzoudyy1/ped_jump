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
    local forward = a.launchDir or flat(GetEntityForwardVector(p))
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
    local dir = a.launchDir or GetEntityForwardVector(a.ped)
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

local objects={
    [1]={alias='postel',mode='sed',clip='k9_obj_01',manual=false},
    [2]={alias='postel_leh',mode='leh',clip='k9_obj_02',manual=false},
    [3]={alias='gauc',mode='up',clip='k9_obj_03',manual=false},
    [4]={alias='operka',mode='up',clip='k9_obj_04',manual=false},
    [5]={alias='gauc_dolu',mode='down',clip='k9_obj_05',manual=false},
    [6]={alias='postel_dolu',mode='down',clip='k9_obj_06',manual=false},
    [7]={alias='gauc_gauc',mode='over',clip='k9_obj_07',manual=false},
    [12]={alias='prah',mode='over',clip='k9_obj_12',manual=false},
    [25]={alias='obrubnik',mode='up',clip='k9_obj_25',manual=false},
    [26]={alias='vetev',mode='over',clip='k9_obj_26',manual=false},
    [27]={alias='kmen',mode='over',clip='k9_obj_27',manual=false},
    [28]={alias='latka',mode='over',clip='k9_obj_28',manual=false},
    [29]={alias='prikop',mode='over',clip='k9_obj_29',manual=false},
    [30]={alias='kruh',mode='over',clip='k9_obj_30',manual=false},
    [31]={alias='okno',mode='over',clip='k9_obj_31',manual=false},
    [32]={alias='serie',mode='over',clip='k9_obj_32',manual=false},
    [33]={alias='bedna',mode='up',clip='k9_obj_33',manual=false},
    [34]={alias='zed',mode='up',clip='k9_obj_34',manual=false},
    [35]={alias='vysoka_zed',mode='up',clip='k9_obj_35',manual=false},
    [36]={alias='lavicka',mode='up',clip='k9_obj_36',manual=false},
    [37]={alias='kamen',mode='up',clip='k9_obj_37',manual=false},
    [39]={alias='schody',mode='up',clip='k9_obj_39',manual=false},
    [40]={alias='nedosah',mode='touch',clip='k9_obj_40',manual=true},
    [41]={alias='ocichat',mode='touch',clip='k9_obj_41',manual=true},
    [42]={alias='schod',mode='down',clip='k9_obj_42',manual=false},
    [43]={alias='plosina_dolu',mode='down',clip='k9_obj_43',manual=false},
    [49]={alias='kufr',mode='sed',clip='k9_obj_49',manual=false},
    [50]={alias='sedadlo',mode='up',clip='k9_obj_50',manual=false},
    [51]={alias='box',mode='rest',clip='k9_obj_51',manual=true},
    [52]={alias='kufr_dolu',mode='down',clip='k9_obj_52',manual=false},
    [53]={alias='rampa',mode='step',clip='k9_obj_53',manual=true},
    [54]={alias='auto',mode='touch',clip='k9_obj_54',manual=true},
    [55]={alias='bariera',mode='over',clip='k9_obj_55',manual=false},
    [56]={alias='stul',mode='up',clip='k9_obj_56',manual=false},
    [58]={alias='molo',mode='down',clip='k9_obj_58',manual=false},
    [63]={alias='breh',mode='up',clip='k9_obj_63',manual=false},
    [66]={alias='micek',mode='catch',clip='k9_obj_66',manual=false},
    [67]={alias='frisbee',mode='catch',clip='k9_obj_67',manual=false},
    [68]={alias='aport',mode='over',clip='k9_obj_68',manual=false},
    [71]={alias='hracka',mode='play',clip='k9_obj_71',manual=true},
    [76]={alias='pelech',mode='rest',clip='k9_obj_76',manual=true},
}
local function isUp(o)
    return o and (o.mode=='up' or o.mode=='sed' or o.mode=='leh')
end
local function platformClip(name)
    if name=='k9_platform' then return true end
    return isUp(objects[tonumber(name:match('^k9_obj_(%d+)$') or '')])
end
local selected,manual
local function info(msg)
    print('[K9] '..msg)
    TriggerEvent('chat:addMessage',{args={'K9',msg}})
end
local function stopManual()
    if manual and samePed(manual) then StopAnimTask(manual.ped,motionDict,manual.clip,6.0) end
    manual=nil
end
local function chosen(p)
    if selected and (p~=selected.ped or not samePed(selected) or elapsed(selected.start)>30000) then selected=nil end
    return selected and objects[selected.id]
end
local function manualSafe(p)
    return DoesEntityExist(p) and allowed(GetEntityModel(p)) and not IsEntityDead(p)
        and not IsPedInAnyVehicle(p,true) and not IsEntityInWater(p) and not IsPedRagdoll(p)
        and not IsEntityAttached(p) and not airborne(p) and not traversing(p)
        and not (current and current.busy) and not uiOpen() and IsPlayerControlOn(PlayerId())
end
local function objectCommand(args,preview)
    local p=PlayerPedId()
    local token=(args[1] or ''):lower()
    if token=='stop' then selected=nil;stopManual();return info('Zrušeno.') end
    local id=tonumber(token)
    if not id then for k,v in pairs(objects) do if v.alias==token then id=k end end end
    local o=objects[id]
    if not o then
        for i=1,80 do if objects[i] then print(i,objects[i].alias,objects[i].mode) end end
        return info('Seznam ve F8. Např. /k9obj postel, /k9obj stop, /k9preview 1.')
    end
    if not motion(GetEntityModel(p),o.clip) or not manualSafe(p) then return info('Potřebuješ DWX na souši a volné ovládání.') end
    stopManual()
    selected=nil
    if not preview and not o.manual then
        selected={id=id,ped=p,model=GetEntityModel(p),start=GetGameTimer()}
        return info(o.alias..(o.mode=='down' and ' – do 30 s sejdi z hrany.' or ' – do 30 s stiskni mezerník.'))
    end
    local action={ped=p,model=GetEntityModel(p),clip=o.clip}
    manual=action
    CreateThread(function()
        local start=GetGameTimer()
        RequestAnimDict(motionDict)
        while not HasAnimDictLoaded(motionDict) and elapsed(start)<2000 do Wait(20) end
        if manual~=action then return end
        if not samePed(action) or not manualSafe(p) or not HasAnimDictLoaded(motionDict) then stopManual();return end
        local duration=GetAnimDuration(motionDict,o.clip)
        if duration<=0 then stopManual();return info('Klip se nenačetl.') end
        TaskPlayAnim(p,motionDict,o.clip,6.0,-5.0,math.ceil(duration*1000),32,1.0,false,false,false)
        start=GetGameTimer()
        while manual==action and samePed(action) and manualSafe(p) and elapsed(start)<duration*1000 do Wait(40) end
        if manual==action then stopManual() end
    end)
end
RegisterCommand('k9obj',function(_,args) objectCommand(args,false) end,false)
RegisterCommand('k9preview',function(_,args) objectCommand(args,true) end,false)

-- Známé typy mají přednost před odhadem výšky.
local propIds={}
for id,names in pairs({
    [1]={'v_res_msonbed','v_res_tre_bed1','v_res_mbbed','v_res_d_bed'},
    [3]={'prop_couch_01','prop_couch_03','prop_couch_lg_02','v_res_tre_sofa_s'},
    [36]={'prop_bench_01a','prop_bench_02','prop_bench_03','prop_bench_06','prop_bench_08'},
    [33]={'prop_box_wood02a_pu','prop_box_wood05a','prop_box_wood01a'},
    [56]={'prop_table_03','prop_table_04','prop_table_05'}
}) do for _,name in ipairs(names) do propIds[modelKey(name)]=id end end
local function identify(scene)
    local entity=scene and scene.face and scene.face.entity
    if entity and entity~=0 and DoesEntityExist(entity) then
        return objects[propIds[modelKey(GetEntityModel(entity))]]
    end
end
-- Měříme skutečnou rychlost po směru letu. Náraz ukončí korekci.
local function airSpeed(a,pos,t,vel)
    local v=a.entryVelocity
    local speed=#v
    local dt=t-a.sampleT
    local delta=flat(pos-a.samplePos)
    a.sampleT,a.samplePos=t,pos
    if HasEntityCollidedWithAnything(a.ped) and (pos.z-a.originZ>0.04 or t>0.08) then return false end
    if dt>0.003 and dt<0.09 and speed>0.2 and t>0.04 then
        local measured=(delta.x*v.x+delta.y*v.y)/(dt*speed)
        if measured<0 or measured>speed*2.5 then measured=speed end
        local drift=speed-measured
        if #flat(flat(vel)-v)>0.1 and a.trim<0.001 and not a.previousLoss then drift=0 end
        a.previousLoss=measured<speed*0.995
        if math.abs(drift)<0.005*speed then drift=0 end
        a.trim=math.max(0,math.min(speed*0.35,a.trim+math.min(0.55,dt*16)*drift))
    end
    local target=v*(1+a.trim/math.max(speed,0.001))
    -- GTA already applies 1 g. Integrate only the extra downward acceleration.
    local vz=vel.z
    -- Recover upward speed lost to animation damping, never restart an ended ascent.
    if vz>0.1 and t<a.apex and pos.z>a.originZ and dt>0 and dt<0.1
        and airborne(a.ped) and not IsEntityInWater(a.ped) and not HasEntityCollidedWithAnything(a.ped) then
        local expected=a.lift-GRAVITY*t
        local limit=math.sqrt(math.max(0,a.lift*a.lift-2*GRAVITY*(pos.z-a.originZ)))
        vz=math.max(vz,math.min(expected,limit))
    end
    if vz<0 and dt>0 and dt<0.1 and airborne(a.ped) and not IsEntityInWater(a.ped) then
        vz=vz-GRAVITY*(a.fallScale-1)*math.min(dt,-vz/GRAVITY)
    end
    SetEntityVelocity(a.ped,target.x,target.y,vz)
    return true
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
            -- Vrchol klipu sleduje svislou rychlost, kontakt vzdálenost od dopadu.
            local platform = platformClip(clip.clip)
            local first,mid,last,total = platform and 21 or 16,platform and 38 or 28,platform and 47 or 40,platform and 75 or 67
            local vz=GetEntityVelocity(a.ped).z
            local frame
            if vz>0 and t<a.apex+0.08 then
                local u=math.max(0,math.min(1,1-vz/a.lift))
                frame=first+(mid-first)*u
            else
                local remaining=GetEntityCoords(a.ped).z-a.touchZ
                local u=1-math.sqrt(math.max(0,remaining)/a.descent)
                frame=mid+(last-mid)*math.max(0,math.min(1,u))
            end
            a.phase=math.max(a.phase or first,frame)
            SetEntityAnimSpeed(a.ped,clip.dict,clip.clip,0.0)
            SetEntityAnimCurrentTime(a.ped,clip.dict,clip.clip,a.phase/total)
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
local function finishLanding(p,name,start,ms)
    local first,count=47,75
    local o=objects[tonumber(name:match('^k9_obj_(%d+)$') or '')]
    if name=='k9_drop' or (o and o.mode=='down') then first=45
    elseif not platformClip(name) then first,count=40,67 end
    local u=math.min(1.0,elapsed(start)/(ms or 220))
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
        local o=chosen(p)
        local drop = motion(model,o and o.mode=='down' and o.clip or 'k9_drop')
        if drop and o and o.mode=='down' then selected=nil end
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
        if landed then finishLanding(p,a.clip.clip,landed,a.landMs) end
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

-- Směr ovládání je vůči kameře. Dvě klávesy nezvyšují rychlost.
local function wishDirection()
    local x,y=GetControlNormal(0,30),-GetControlNormal(0,31)
    if x*x+y*y<0.04 then return end
    local yaw=math.rad(GetGameplayCamRot(2).z)
    local v=vector3(x*math.cos(yaw)-y*math.sin(yaw),x*math.sin(yaw)+y*math.cos(yaw),0.0)
    return v/#v
end

local function prepareLeap(a)
    local p=a.ped
    local face=a.launchDir and math.deg(math.atan(-a.launchDir.x,a.launchDir.y))
    local dwell=math.max(0,math.min(180,Config.GatherMs or 110))
    local ms=math.max(1,math.min(dwell*(1-0.65*a.stride),200-elapsed(a.start)))
    if a.object and (a.object.mode=='sed' or a.object.mode=='leh') then ms=460 end
    local ready=a.clip and a.clip.dwx and HasAnimDictLoaded(a.clip.dict) and startDogClip(a)
    if a.seated and not ready then return false end
    if not ready and not face then return true end
    local start=GetGameTimer()
    local heading=face and GetEntityHeading(p)
    repeat
        if not canLaunch(a) then return false end
        local u=math.min(1,elapsed(start)/math.max(1,ms))
        if face then
            local turn=(face-heading+180)%360-180
            SetEntityHeading(p,heading+turn*u*u*(3-2*u))
        end
        if ready and IsEntityPlayingAnim(p,a.clip.dict,a.clip.clip,3) then
            local platform=platformClip(a.clip.clip)
            local first=platform and 21 or 16
            local from=ms>300 and 0 or (platform and 8 or 2)+a.stride*5
            SetEntityAnimSpeed(p,a.clip.dict,a.clip.clip,0.0)
            SetEntityAnimCurrentTime(p,a.clip.dict,a.clip.clip,(from+(first-from)*u)/(platform and 75 or 67))
        end
        if u>=1 then break end
        Wait(0)
    until false
    return true
end

-- Older installations keep their config.lua. Use the same defaults there.
local dogTuning=Config.DogJump or {}
-- Isolate the new arc from 2.0.1 defaults retained by the updater.
local arc=dogTuning.Arc or {}
local fallScale=math.max(1,math.min(3,dogTuning.FallGravity or 1.65))
local function dogFlight(rise,height)
    if height>rise then return nil end
    return math.sqrt(2*rise/GRAVITY)+math.sqrt(2*(rise-height)/(GRAVITY*fallScale))
end

local function dogJump(a)
    clearPose()
    local p = a.ped
    local runSpeed = #a.entryVelocity
    local ratio = (runSpeed - Config.RunStart) / math.max(0.1, Config.FullSprint - Config.RunStart)
    ratio = math.max(0.0, math.min(1.0, ratio))
    a.sprint = a.shift or ratio > 0.35
    -- Stejná výška pro všechna plemena. Shift sám psa nerozběhne.
    local runHeight = (arc.Height or 0.72)*(1-ratio)+(arc.Sprint or 1.04)*ratio
    requestClip(a)
    a.stride=ratio
    a.landMs=math.floor(230-115*ratio)
    local wish=a.wish or wishDirection()
    if a.seated then
        if not a.clip or not a.clip.dwx then return end
        a.object=objects[1]
        a.clip.clip=a.object.clip
        local waitStart=GetGameTimer()
        while not HasAnimDictLoaded(a.clip.dict) do
            if not canLaunch(a) or elapsed(waitStart)>1500 then return end
            Wait(0)
        end
        if GetAnimDuration(a.clip.dict,a.clip.clip)<=0 then return end
        local forward=flat(GetEntityForwardVector(p))
        if #forward<0.01 then return end
        a.launchDir=forward/#forward
        a.entryVelocity=a.launchDir*(dogTuning.SitSpeed or 1.85)
        runHeight=arc.SitHeight or 0.62
    elseif wish then
        local minSpeed=math.max(0,Config.BoundSpeed or 3.9)
        a.launchDir=wish
        a.entryVelocity=wish*math.max(runSpeed,minSpeed)
    elseif runSpeed>0.15 then
        a.launchDir=a.entryVelocity/runSpeed
    end
    local scene = not a.seated and Config.AllowClimb and readScene(a) or nil
    local plan
    local pick=not a.seated and chosen(p)
    if pick and pick.mode=='down' then pick=nil end
    local obj=pick or identify(scene)
    if scene and scene.face and fresh(a, scene) then
        -- Úzký sedák ověřit v podélném směru, ne jen na jeho hraně.
        local candidate
        if obj==objects[36] then
            local top=findTop(p,scene)
            if top then
                local point=scene.feet+scene.direction*(scene.distance+0.24)
                local side=vector3(-scene.direction.y,scene.direction.x,0)
                local supported=true
                for _,d in ipairs({-0.42,0,0.42}) do
                    local hit=readProbe(surfaceProbe(p,point+side*d,top.z+0.2,top.z-0.16))
                    if not walkable(hit) or math.abs(hit.point.z-top.z)>0.1 then supported=false end
                end
                if supported then candidate={top=top,landing=vector3(point.x,point.y,top.z),rise=top.z-scene.feet.z+0.25,bench=true} end
            end
        end
        candidate=candidate or obstaclePlan(a, scene)
        if candidate and hasRoom(a, scene, candidate) and fresh(a, scene) then plan = candidate end
    end
    if not canLaunch(a) then return end
    local origin = GetEntityCoords(p)
    local low, high = GetModelDimensions(a.model)
    local radius = math.min(0.23, math.max(0.09, (high.x - low.x) * 0.4))
    local head = origin + UP * math.max(radius, high.z - radius + 0.02)
    local rise = runHeight
    -- Keep reachable object landings even with a lower flat jump.
    if plan and plan.landing.z-scene.feet.z>0.15 then
        rise=math.max(rise,math.min(0.78+0.38*ratio,plan.landing.z-scene.feet.z+0.12))
    end
    -- U cíleného skoku ze stoje volíme vzdálenost podle opory pod tlapkami.
    if plan and a.clip and a.clip.dwx and plan.landing.z-scene.feet.z>0.15 and runSpeed<0.3 then
        local height=plan.landing.z-scene.feet.z
        local duration=dogFlight(rise,height)
        if duration and height+0.055<=rise then
            a.entryVelocity=flat(plan.landing-scene.feet)/duration
            a.launchDir=scene.direction
        end
    end
    if plan then
        local along = a.entryVelocity.x*scene.direction.x + a.entryVelocity.y*scene.direction.y
        local height = plan.landing.z-scene.feet.z
        local time = dogFlight(rise,height)
        if plan.top.z-scene.feet.z+0.055>rise or not time or along*time<scene.distance then plan=nil end
    end
    local top=head+UP*rise
    local roof=startProbe(p,head,top,radius)
    local sweep=startProbe(p,top,top+a.entryVelocity*math.sqrt(2*rise/GRAVITY),radius)
    local ceiling=readProbe(roof)
    local overhead=readProbe(sweep)
    local clearArc=ceiling and not ceiling.hit and overhead and not overhead.hit
    if not canLaunch(a) then return end
    if ceiling and ceiling.hit then
        log('K9: nad hlavou je překážka.')
        return
    end
    if plan and not fresh(a, scene) then plan = nil end
    if a.clip and a.clip.dwx then
        local up=plan and plan.landing.z-scene.feet.z>0.15
        if pick and isUp(pick) and not up then
            info('Chybí ověřená plocha nebo je hrana příliš vysoko. Zkus jinou pozici.')
            return
        end
        if up then
            if not isUp(obj) then obj=objects[plan.landing.z-scene.feet.z<0.32 and 25 or 33] end
        elseif not pick and plan then
            obj=objects[plan.top.z-scene.feet.z<0.4 and 26 or 28]
        elseif not pick then obj=nil end
        if obj then
            a.object=obj
            a.clip.clip=obj.clip
            if pick then selected=nil end
        end
    end
    local speed = math.sqrt(2.0 * GRAVITY * rise)
    local horizontal = a.entryVelocity
    local travel = horizontal / math.max(#horizontal,0.001)
    local maintain, flew = true, false
    log(('K9: XY %.2f / %.2f m/s, výška %.2f m'):format(horizontal.x,horizontal.y,rise))
    protect(p)
    local apexTime = speed / GRAVITY
    local landingHeight = plan and (plan.landing.z - scene.feet.z) or 0.0
    a.flightTime = dogFlight(rise,landingHeight) or 2.0 * apexTime
    a.animationMs = math.floor(a.flightTime * 1000 + 900)

    if not prepareLeap(a) or not canLaunch(a) then return end
    local start=GetEntityCoords(p)
    if plan and runSpeed<0.3 and #flat(start-scene.origin)>0.22 then return end
    a.samplePos,a.sampleT,a.trim,a.originZ=start,0,0,start.z
    a.fallScale=fallScale
    a.touchZ=start.z+landingHeight
    a.descent=math.max(.01,rise-landingHeight)
    a.lift,a.apex=speed,apexTime
    local started = GetGameTimer()
    local peak, assisted = 0.0, false
    local liftCount=0
    local lastTime=0
    local recover=clearArc and dogTuning.RecoverLift~=false
        and #flat(start-origin)<0.35 and math.abs(start.z-origin.z)<0.1
    -- Od prvního snímku jediný šikmý odraz. Sestup řídí gravitace.
    SetEntityVelocity(p,horizontal.x,horizontal.y,speed)
    while elapsed(started) < 1800 do
        Wait(0)
        if not canAct(a) or traversing(p) then break end
        local pos = GetEntityCoords(p)
        local dz = pos.z - start.z
        local t = elapsed(started) / 1000.0
        local vel = GetEntityVelocity(p)
        -- A grounded movement task can consume the whole Z impulse before
        -- IsEntityInAir becomes true. Check actual travel against the launch arc.
        local dt=t-lastTime
        lastTime=t
        local contact=HasEntityCollidedWithAnything(p)
        if not maintain or t>=apexTime or dt>0.10 or dz< -0.035
            or IsEntityInWater(p) or (contact and (flew or dz>0.04 or t>0.08))
            or (flew and dz<peak-0.045) then recover=false end
        if recover and dt>0 then
            local expected=speed*t-0.5*GRAVITY*t*t
            local gap=expected-dz
            if gap>0.012 and vel.z<speed-GRAVITY*t+0.15 then
                local step=math.min(gap,0.12,dt*(speed+0.6))
                SetEntityCoordsNoOffset(p,pos.x,pos.y,pos.z+step,true,true,false)
                pos=GetEntityCoords(p)
                dz=pos.z-start.z
                liftCount=liftCount+1
                vel=vector3(vel.x,vel.y,math.max(vel.z,speed-GRAVITY*t))
            end
        end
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
        elseif a.clip and not a.played and t>=0.045 and t<apexTime*0.6
            and airborne(p) and HasAnimDictLoaded(a.clip.dict) then
            startDogClip(a)
            vel = GetEntityVelocity(p)
        elseif a.clip then
            checkDogClip(a, t)
        end
        local air = airborne(p) or (recover and dz>0.035)
        if air then flew = true end
        if maintain and (air or recover or (not flew and t<0.10)) then
            maintain=airSpeed(a,pos,t,vel)
            if plan and plan.bench and runSpeed<0.3 and t>apexTime then
                local u=math.min(1,(t-apexTime)/math.max(.04,a.flightTime-apexTime))
                SetEntityHeading(p,math.deg(math.atan(-travel.x,travel.y))+90*u)
            end
        elseif flew and not air and t>0.12 and math.abs(vel.z)<0.5 then
            local landed = a.clip and a.clip.dwx and a.played and GetGameTimer()
            if not landed then releaseClip(a) end
            if maintain and runSpeed>=Config.RunStart then resumeRun(a,travel,runSpeed,landed) end
            if landed then
                while canAct(a) and not airborne(p) and not IsEntityInWater(p)
                    and IsEntityPlayingAnim(p,motionDict,a.clip.clip,3)
                    and not finishLanding(p,a.clip.clip,landed,a.landMs) do Wait(0) end
            end
            break
        end
        if dz < -0.10 or dz > rise + 0.45 then break end

        -- Pouze jednou zopakovat celý odraz, když GTA vůbec neopustilo zem.
        if not assisted and not flew and maintain and t>=0.045 and t<0.16
            and math.abs(dz)<0.035 and math.abs(vel.z)<0.3 and not HasEntityCollidedWithAnything(p) then
            assisted=true
            SetEntityVelocity(p,horizontal.x,horizontal.y,speed)
        end
        if not flew and t>0.20 then break end
    end
    if a.report then
        print(('[ped_jump 2.0.3] target=%.2fm peak=%.2fm liftFrames=%d clear=%s'):format(rise,peak,liftCount,tostring(clearArc)))
    end
    if not a.confirmed then log('K9: GTA nepotvrdilo animaci.') end
    log(('K9: naměřená výška %.2f m, asistence=%s'):format(peak, tostring(assisted)))
end

local function perform(a, letGameStart)
    if a.seated or a.physicsOnly and dogs[modelKey(a.model)] then return dogJump(a) end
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

local function jumpPressed(seated,report)
    seated = seated == true
    log('K9 v2.0.3: přijat požadavek na skok.')
    local p = PlayerPedId()
    if not DoesEntityExist(p) or IsPedInAnyVehicle(p, true) then return end
    local model = GetEntityModel(p)
    if not allowed(model) then return end
    if deepWater(p) or IsPedSwimming(p) or IsPedSwimmingUnderWater(p) then return end
    local old = current
    if old and samePed(old) and (old.busy or elapsed(old.start) < old.cooldown or old.held) then
        if seated then return end
        old.held = true
        maskJump(old)
        return
    end
    if old then releaseClip(old) end
    local a = { ped = p, model = model, start = GetGameTimer(), frame = GetFrameCount(),
        cooldown = Config.CooldownMs, physicsOnly = physicsOnly[modelKey(model)], report = report==true, held = not seated, seated = seated, busy = false }
    current = a
    if not canLaunch(a) then
        -- GTA může odraz spustit ještě před callbackem. I tak dodržíme jeho cooldown.
        if not traversing(p) then a.cooldown = 0 end
        guardInput(a, false)
        log('Vstup zablokoval stav hráče nebo rozhraní.')
        return
    end
    stopManual()
    a.shift = IsControlPressed(0,21) or IsDisabledControlPressed(0,21)
    a.entryVelocity = flat(GetEntityVelocity(p))
    if dogs[modelKey(model)] then a.wish=wishDirection() end
    a.busy, a.startZ = true, GetEntityCoords(p).z
    -- První snímek patří standardnímu ovládání GTA, včetně původní volby vault/climb.
    local letGameStart = not a.seated and not a.physicsOnly and Config.AllowClimb and IsControlEnabled(0, JUMP)
    guardInput(a, letGameStart)
    CreateThread(function()
        local ok, err = xpcall(perform, debug.traceback, a, letGameStart)
        releaseClip(a)
        a.busy = false
        if not ok then print(('[ped_jump] %s'):format(err)) end
    end)
end

RegisterCommand('+ped_jump_action', jumpPressed, false)
RegisterCommand('k9sitjump',function()
    local p=PlayerPedId()
    if not manualSafe(p) or #flat(GetEntityVelocity(p))>0.20 then
        return info('Stand still on dry ground before using /k9sitjump.')
    end
    if not motion(GetEntityModel(p),objects[1].clip) then
        return info('The seated jump requires dwxunit and DWX Motion.')
    end
    jumpPressed(true)
end,false)

RegisterCommand('k9test', function()
    local p = PlayerPedId()
    print(('[ped_jump] model=%s visible=%s alpha=%s control=%s frozen=%s collision=%s ui=%s air=%s task=%s'):format(
        GetEntityModel(p), tostring(IsEntityVisible(p)), GetEntityAlpha(p), tostring(IsPlayerControlOn(PlayerId())),
        tostring(IsEntityPositionFrozen(p)), tostring(HasCollisionLoadedAroundEntity(p)), tostring(uiOpen() or false),
        tostring(airborne(p)), tostring(traversing(p) or taskPending(p, JUMP_TASK) or taskPending(p, CLIMB_TASK))))
    jumpPressed(false,true)
    if current then current.held = false end
end, false)

RegisterCommand('-ped_jump_action', function()
    if current then current.held = false end
end, false)

RegisterKeyMapping('+ped_jump_action', 'Ped Jump – skok / překonání překážky', 'keyboard', 'SPACE')

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    stopped = true
    stopManual()
    if HasAnimDictLoaded(motionDict) then RemoveAnimDict(motionDict) end
    clearFallOwner()
    releaseWater()
    restoreRagdoll()
    if current then
        releaseClip(current)
        current = nil
    end
end)
