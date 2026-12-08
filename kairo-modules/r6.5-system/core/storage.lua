function read(p)
    for _,file in ipairs({p,p..'.bak'}) do
        local f=io.open(file,'rb'); if f then local s=f:read('*a'); f:close(); local d=utils.parse_json(s); if type(d)=='table' then return d end end
    end
    return {}
end
function write(p,d,encoded)
    local s=encoded or utils.format_json(d); if not s then return false end
    local f=io.open(p..'.tmp','wb'); if not f then return false end
    local written=f:write(s);local closed=f:close()
    if not written or not closed then os.remove(p..'.tmp');return false end
    os.remove(p..'.bak'); os.rename(p,p..'.bak')
    if not os.rename(p..'.tmp',p) then os.rename(p..'.bak',p); return false end
    return true
end
