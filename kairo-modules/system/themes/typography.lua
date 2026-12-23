local ok_ffi,ffi=pcall(require,'ffi')
local use_ffi=ok_ffi and jit and jit.os=='Windows' and not rawget(_G,'__KAIRO_MOCK')
local gdi32,user32
if use_ffi then
    pcall(ffi.cdef,[[
        typedef struct {
            int32_t lfHeight;
            int32_t lfWidth;
            int32_t lfEscapement;
            int32_t lfOrientation;
            int32_t lfWeight;
            uint8_t lfItalic;
            uint8_t lfUnderline;
            uint8_t lfStrikeOut;
            uint8_t lfCharSet;
            uint8_t lfOutPrecision;
            uint8_t lfClipPrecision;
            uint8_t lfQuality;
            uint8_t lfPitchAndFamily;
            uint16_t lfFaceName[32];
        } KAIRO_LOGFONTW;
        typedef int (__stdcall *KAIRO_FONTENUMPROCW)(const KAIRO_LOGFONTW *lpelfe, const void *lpntme, uint32_t FontType, intptr_t lParam);
        void* GetDC(void *hWnd);
        int ReleaseDC(void *hWnd, void *hDC);
        int EnumFontFamiliesExW(void *hdc, KAIRO_LOGFONTW *lpLogfont, KAIRO_FONTENUMPROCW lpProc, intptr_t lParam, uint32_t dwFlags);
    ]])
    local ok1,l1=pcall(ffi.load,'gdi32')
    local ok2,l2=pcall(ffi.load,'user32')
    if ok1 and ok2 then gdi32,user32=l1,l2 else use_ffi=false end
end

local function utf16_to_utf8(arr,max_len)
    local out={}
    for i=0,max_len-1 do
        local c=arr[i]
        if c==0 then break end
        if c<128 then out[#out+1]=string.char(c)
        elseif c<2048 then out[#out+1]=string.char(192+math.floor(c/64),128+c%64)
        else out[#out+1]=string.char(224+math.floor(c/4096),128+math.floor(c/64)%64,128+c%64) end
    end
    return table.concat(out)
end

X.font_roles={'font_ui','font_timer','font_technical','font_media'}
local defaults={font_ui='Zen Kaku Gothic New',font_timer='D-DIN',font_technical='IBM Plex Sans',font_media='Zen Kaku Gothic New'}
local default_aliases={font_ui={'Zen Kaku Gothic New','Zen Kaku Gothic New Regular'},font_timer={'D-DIN','D DIN'},font_technical={'IBM Plex Sans','IBM Plex Sans Condensed'},font_media={'Zen Kaku Gothic New','Zen Kaku Gothic New Regular'}}
local resolved_defaults={}
function X.valid_font(v)
    return type(v)=='string' and #v>0 and #v<=180 and not v:find('[%c{}\\]') and v:match('%S')~=nil
end
X.font_inventory={};X.font_scan_state='Not scanned'
function X.font_options()
    local result,seen={'Original'},{original=true}
    local function append(v) if X.valid_font(v) and not seen[v:lower()] then seen[v:lower()]=true;result[#result+1]=v end end
    for _,v in ipairs(X.font_inventory) do append(v) end
    if X.font_scan_state~='Ready' then for _,v in ipairs({'Segoe UI','Meiryo UI','Meiryo','M PLUS 1p'}) do append(v) end end
    for _,key in ipairs(X.font_roles) do append(prefs[key]) end
    return result
end
function X.update_font_options()
    if X.font_scan_state=='Ready' and X.resolve_family then for key,aliases in pairs(default_aliases) do resolved_defaults[key]=X.resolve_family(aliases) or 'Original' end end
    local opts=X.font_options()
    for _,key in ipairs(X.font_roles) do local r=X.setting_specs and X.setting_specs[key];if r then r.values=opts end end
    if X.search_index_reset then X.search_index_reset() end
end
local function scan_fonts_ffi()
    if not (use_ffi and gdi32 and user32) then return nil end
    local hdc=user32.GetDC(nil)
    if hdc==nil then return nil end
    local found,seen={},{}
    local lf=ffi.new('KAIRO_LOGFONTW')
    lf.lfCharSet=1
    local cb=ffi.cast('KAIRO_FONTENUMPROCW',function(lpelfe)
        local name=utf16_to_utf8(lpelfe.lfFaceName,32)
        if name~='' and name:sub(1,1)~='@' and X.valid_font(name) then
            local k=name:lower()
            if not seen[k] then seen[k]=true;found[#found+1]=name end
        end
        return 1
    end)
    local ok=pcall(function() gdi32.EnumFontFamiliesExW(hdc,lf,cb,0,0) end)
    cb:free()
    user32.ReleaseDC(nil,hdc)
    if not ok or #found==0 then return nil end
    return found
end
function X.scan_fonts(force)
    if X.font_scan_state=='Scanning' or (not force and X.font_scan_state~='Not scanned') then return end
    local selected=mode=='setting-values' and X.setting_detail and X.setting_detail.font and X.setting_detail.values[sel-1]
    local ffi_fonts=scan_fonts_ffi()
    if ffi_fonts then
        table.sort(ffi_fonts,function(a,b) return a:lower()<b:lower() end)
        X.font_inventory=ffi_fonts;X.font_scan_state='Ready'
        X.update_font_options()
        if selected then for i,v in ipairs(X.setting_detail.values) do if v==selected then sel=i+1;offset=math.max(0,sel-6);break end end end
        dirty=true;X.invalidate()
        return
    end
    if package.config:sub(1,1)~='\\' then
        X.font_scan_state='Scanning';dirty=true
        mp.command_native_async({name='subprocess',args={'fc-list',':','family'},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
            local found,seen={},{}
            if ok and res and res.status==0 then
                for line in tostring(res.stdout or ''):gmatch('[^\r\n]+') do
                    for v in line:gmatch('[^,]+') do
                        v=v:match('^%s*(.-)%s*$')
                        if X.valid_font(v) and not seen[v:lower()] then found[#found+1]=v;seen[v:lower()]=true end
                    end
                end
            end
            if #found>0 then table.sort(found,function(a,b) return a:lower()<b:lower() end);X.font_inventory=found;X.font_scan_state='Ready' else X.font_scan_state='Unavailable' end
            X.update_font_options();if selected and mode=='setting-values' and X.setting_detail and X.setting_detail.font and X.setting_detail.values then for i,v in ipairs(X.setting_detail.values) do if v==selected then sel=i+1;offset=math.max(0,sel-6);break end end end;dirty=true;X.invalidate()
        end)
        return
    end
    X.font_scan_state='Scanning';dirty=true
    X.ps([=[
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)
Add-Type -AssemblyName System.Drawing
$fonts=New-Object System.Drawing.Text.InstalledFontCollection
$fonts.Families | ForEach-Object { [Console]::WriteLine($_.Name) }
$fonts.Dispose()
]=],function(ok,out)
        local found,seen={},{}
        if ok then for v in tostring(out or ''):gmatch('[^\r\n]+') do v=v:match('^%s*(.-)%s*$');if X.valid_font(v) and not seen[v:lower()] then found[#found+1]=v;seen[v:lower()]=true end end end
        if #found>0 then table.sort(found,function(a,b)return a:lower()<b:lower() end);X.font_inventory=found;X.font_scan_state='Ready' else X.font_scan_state='Unavailable' end
        X.update_font_options();if selected and mode=='setting-values' and X.setting_detail and X.setting_detail.font and X.setting_detail.values then for i,v in ipairs(X.setting_detail.values) do if v==selected then sel=i+1;offset=math.max(0,sel-6);break end end end;dirty=true;X.invalidate()
    end)
end
local valid_by_role={}
function X.font_face(face)
    -- All UI text and text measurement share the user's explicit weight.
    -- Page-level emphasis must not silently enable synthetic bold.
    local bold=prefs.font_weight=='Bold'
    local original=face or JP;local key
    if original=='KAIRO_TIMER' then key='font_timer';original='Segoe UI'
    elseif original=='KAIRO_MEDIA' then key='font_media';original=JP
    elseif original=='KAIRO_MEDIA_EN' then key='font_media';original=EN
    elseif original:sub(1,15)=='KAIRO_SPECIMEN:' then local family=original:sub(16);return X.valid_font(family) and family or EN,bold
    elseif original==NUM then key='font_technical'
    elseif original==JP or original==EN then key='font_ui' end
    local selected=key and prefs[key]
    if selected and selected==defaults[key] and X.font_scan_state=='Ready' then selected=resolved_defaults[key] or selected end
    if selected and selected~='Original' and (valid_by_role[key]==selected or X.valid_font(selected)) then
        valid_by_role[key]=selected
        original=selected
    elseif key=='font_ui' and prefs.font_weight~='Original' then
        original=prefs.font_weight=='Thin' and 'M PLUS 1p Thin' or prefs.font_weight=='Light' and 'M PLUS 1p Light' or 'M PLUS 1p'
    end
    return original,bold
end
function X.timer_text(x,y,s,size,color,align,clip,outline,max_width)
    s=tostring(s or '');local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local cell=size*.59*scale;local narrow=size*.29*scale;local width=0
    for i=1,#s do local ch=s:sub(i,i);width=width+(ch:match('%d') and cell or narrow) end
    if max_width and width>max_width then local factor=max_width/width;size=size*factor;cell=cell*factor;narrow=narrow*factor;width=max_width end
    local col=(align-1)%3;local row=math.floor((align-1)/3)
    local left=x-(col==1 and width/2 or col==2 and width or 0)
    local a=row*3+2
    for i=1,#s do local ch=s:sub(i,i);local w=ch:match('%d') and cell or narrow
        if ch~=' ' then txt(left+w/2,y,ch,size,color,a,'KAIRO_TIMER',clip,false,true,outline) end;left=left+w
    end
end
function X.font_preview(x,y,w,h)
    rect(x,y,w,h,C.deep);rect(x,y,w,1,C.edge)
    local clip={x+6,y+2,x+w-6,y+h-2}
    txt(x+10,y+9,X.language_text('書体見本','TYPE SPECIMEN'),10,C.jade,7,EN,clip)
    txt(x+10,y+36,'Playback / 再生設定',15,C.pearl,7,EN,clip,false,true)
    X.timer_text(x+10,y+79,'01:24:38',22,C.lcd,7,clip)
    txt(x+10,y+125,'FLAC / 44.1 kHz',10,C.mute,7,NUM,clip,false,true)
    txt(x+10,y+155,'偶然の空',20,C.pearl,7,'KAIRO_MEDIA',clip,false,true)
    txt(x+10,y+190,'Media title / 2003',11,C.mute,7,'KAIRO_MEDIA',clip,false,true)
    txt(x+10,y+h-30,X.language_text('検出','Detected')..': '..#X.font_inventory,10,C.jade,7,EN,clip)
    txt(x+10,y+h-16,X.font_scan_state,9,C.mute,7,EN,clip)
end
