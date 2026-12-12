local function gallop(species)
    return { dict = 'creatures@' .. species .. '@move', clip = 'gallop' }
end

local shepherd = gallop('rottweiler')
local retriever = gallop('retriever')
local smallDog = gallop('pug')

Config = {
    DogJump = {
        RecoverLift = true, -- Assist a blocked vertical takeoff under a clear ceiling
        Arc = { Height = 0.72, Sprint = 1.04, SitHeight = 0.62 }, -- Target height in metres
        FallGravity = 1.65, -- Gravity multiplier after the apex
        SitSpeed = 1.85, -- m/s
    },
    GatherMs = 110, -- krátké přikrčení, ve sprintu se zkrátí
    BoundSpeed = 3.9, -- minimální rychlost šikmého odrazu s drženým směrem (m/s)
    DwxMotion = true, -- vlastní animace pouze pro dwxunit
    Swim = {
        Enabled = true,   -- Hráčští pedi bez plavání dostanou pomoc na hladině.
        Speed = 2.0, -- jediná rychlost plavání v m/s
        Depth = 0.48, ExitDepth = 0.27, Target = 0.82, -- podíl ponoření 0 až 1
        HeadAboveWater = 0.055, -- výška středu hlavy nad hladinou v metrech
        ProtectRagdoll = true, -- chránit zvířata i při vstupu do vody
        ForceSurface = { -- pro modely, které hlásí plavání, ale ve vodě stojí
            -- 'muj_k9',
        },
    },
    Enabled = true,          -- false vypne obsluhu klávesy i veškerou logiku resource.
    CooldownMs = 1200,       -- Minimální odstup od přijetí stisku, v milisekundách.
    AllowClimb = true,       -- Mezerník u překážky smí spustit vault nebo výskok na ni.
    Debug = false,           -- Průběh jednotlivých pokusů vypíše do klientské konzole F8.

    -- 'whitelist' povolí jen uvedené modely, 'blacklist' uvedené modely vynechá.
    -- Prázdný seznam v obou režimech povolí všechny. Lze použít jméno i číselný hash.
    FilterMode = 'blacklist',
    Models = {
        -- 'a_c_shepherd',
        -- 1126154828,
    },

    -- Pro add-on, který drží nativní task aktivní i při stání na zemi.
    -- U uvedených modelů tento resource použije rovnou fyziku. Filtr Models platí pořád.
    PhysicsOnlyModels = {
        'a_c_shepherd',
    },

    -- Rozměry jsou v metrech. Tyto hodnoty ovlivňují pouze fyzikální náhradu.
    -- Psi: plynulý přechod od chůze ke sprintu podle rychlosti před odrazem.
    RunStart = 2.0,          -- m/s, začátek bonusu
    FullSprint = 6.5,        -- m/s, od této rychlosti má pes celý bonus
    ProtectLanding = true,   -- potlačí ragdoll ve vzduchu a krátce po dopadu
    LandingGraceMs = 350,    -- čas na stabilizaci po doskoku
    -- Název profilu určuje sadu pohybu při skoku. Psi používají přímý odraz.
    Dogs = {
        dwxunit = 'rottweiler',
        a_c_shepherd = 'rottweiler', a_c_rottweiler = 'rottweiler',
        a_c_chop = 'rottweiler', a_c_chop_02 = 'rottweiler',
        a_c_husky = 'retriever', a_c_retriever = 'retriever',
        a_c_pug = 'pug', a_c_pug_02 = 'pug', a_c_westy = 'pug', a_c_poodle = 'pug',
        -- muj_k9 = 'rottweiler',
    },
    -- Volitelné slovníky po exportu vlastních YCD pro konkrétní kostru.
    -- Klipy: k9_jump, k9_sprint.
    CustomDictionaries = {
        -- rottweiler = 'k9_rottweiler',
        -- retriever = 'k9_retriever',
        -- pug = 'k9_pug',
    },
    JumpHeight = 0.78,       -- Cílová výška chodidel / tlapek při obyčejném odrazu.
    JumpForwardSpeed = 2.4,  -- Cílová dopředná rychlost při chůzi v m/s. Běh si ponechá rychlost.
    MaxClimbHeight = 1.45,   -- Nejvyšší hrana, na kterou smí pomoci fyzika.

    -- Vlastní klip musí odpovídat kostře modelu. Použij jeho skutečný spawn název.
    -- Hodnota false u konkrétního modelu ponechá při náhradním skoku čistou fyziku.
    -- U zvířat krátký úsek cvalu doprovází odraz. Vlastní YCD může dodat přímo skok.
    HumanAnimation = { dict = 'move_jump', clip = 'jump_launch_l' },
    ModelAnimations = {
        a_c_shepherd = shepherd,
        dwxunit = shepherd,
        a_c_husky = retriever,
        a_c_rottweiler = shepherd,
        a_c_chop = shepherd,
        a_c_chop_02 = shepherd,
        a_c_retriever = retriever,
        a_c_pug = smallDog,
        a_c_pug_02 = smallDog,
        a_c_westy = smallDog,
        a_c_poodle = smallDog,
        a_c_cat_01 = gallop('cat'),
        a_c_cat_02 = gallop('cat'),
        a_c_coyote = gallop('coyote'),
        a_c_coyote_02 = gallop('coyote'),
        a_c_deer = gallop('deer'),
        a_c_deer_02 = gallop('deer'),
        a_c_rabbit_01 = gallop('rabbit'),
        a_c_rabbit_02 = gallop('rabbit'),
        a_c_mtlion = gallop('cougar'),
        a_c_mtlion_02 = gallop('cougar'),
        -- muj_k9 = shepherd, -- Custom pes s kompatibilní kostrou.
        -- muj_k9 = { dict = 'moje_k9_animace', clip = 'skok' },
    },

    -- Add-on s jiným jménem může zdědit sadu pohybu původního K9.
    -- Podle hashe aktivního clipsetu poznáme jeho animaci i bez záznamu v ModelAnimations.
    MovementAnimations = {
        [0xC1C7B571] = shepherd,   -- Sada ovčáka a rotvajlera.
        [0xEEBC0D35] = retriever,  -- Sada retrívra a huskyho.
    },

    -- Volitelná klientská kontrola pro vlastní menu/chat, který si nebere NUI focus.
    -- Vrať true po celou dobu otevření. Běžný FiveM chat se rozpozná automaticky.
    -- IsCustomUiOpen = function() return LocalPlayer.state.mojeMenuOtevrene == true end,
}
