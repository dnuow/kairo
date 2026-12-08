local loaded=false
local source=path('~~/kairo-modules/r6.5-system/settings/descriptions_data.lua')
local portuguese_help

function X.load_portuguese_help()
    if portuguese_help then return end
    local help_source=path('~~/kairo-modules/r6.5-system/locales/pt_help.lua')
    local chunk,err
    if setfenv then
        chunk,err=loadfile(help_source)
        if chunk then setfenv(chunk,getfenv(1)) end
    else
        chunk,err=loadfile(help_source,'t',_ENV)
    end
    if not chunk then error('KAIRO Portuguese help: '..tostring(err),0) end
    portuguese_help=chunk()
end

function X.portuguese_help_text(value)
    return portuguese_help and portuguese_help[value]
end

local function ensure_loaded()
    if loaded then return end
    loaded=true
    X.descriptions={}
    X.setting_guidance={}
    X.japanese_help={}
    X.japanese_key_help={}
    local chunk,err
    if setfenv then
        chunk,err=loadfile(source)
        if chunk then setfenv(chunk,getfenv(1)) end
    else
        chunk,err=loadfile(source,'t',_ENV)
    end
    if not chunk then error('KAIRO lazy descriptions: '..tostring(err),0) end
    chunk()
end

local function proxy(field)
    return setmetatable({},{
        __index=function(_,k)
            ensure_loaded()
            return X[field][k]
        end,
        __newindex=function(_,k,v)
            ensure_loaded()
            X[field][k]=v
        end
    })
end

function X.unload_descriptions()
    portuguese_help=nil
    if not loaded then return end
    loaded=false
    X.descriptions=proxy('descriptions')
    X.setting_guidance=proxy('setting_guidance')
    X.japanese_help=proxy('japanese_help')
    X.japanese_key_help=proxy('japanese_key_help')
end

X.descriptions=proxy('descriptions')
X.setting_guidance=proxy('setting_guidance')
X.japanese_help=proxy('japanese_help')
X.japanese_key_help=proxy('japanese_key_help')
