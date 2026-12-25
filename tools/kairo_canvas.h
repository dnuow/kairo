// KAIRO's retained event stream is also the portable renderer's input.
// Decode only the tags emitted by ass_surfaces.lua. Reject unknown shapes
// before publishing a new frame so a whole scene can fall back together.
#include <string>
#include <string_view>
#include <unordered_map>
#include <cmath>
#include <charconv>
namespace canvas {
using View=std::string_view;
static View tag(View line,View key){
    auto i=line.find(key);
    return i==View::npos ? View{} : line.substr(i+key.size());
}
static int number(View& v,int fallback=0){
    while(!v.empty() && (v.front()==' ' || v.front()==',')) v.remove_prefix(1);
    if(v.empty()) return fallback;
    int n;
    auto r=std::from_chars(v.data(),v.data()+v.size(),n);
    if(r.ec!=std::errc{} || n < -2000000 || n > 2000000) return fallback;
    v.remove_prefix(r.ptr-v.data());return n;
}
static float fnumber(View& v,float fallback=0){
    while(!v.empty() && (v.front()==' ' || v.front()==',')) v.remove_prefix(1);
    if(v.empty()) return fallback;
    float n;
    auto r=std::from_chars(v.data(),v.data()+v.size(),n);
    if(r.ec!=std::errc{} || !std::isfinite(n) || n < -2000000.f || n > 2000000.f) return fallback;
    v.remove_prefix(r.ptr-v.data());return n;
}
static int value(View v,int fallback=0){return number(v,fallback);}
static unsigned hex(View v,int digits,unsigned fallback=0){
    unsigned n=0;
    if(v.size()<size_t(digits)) return fallback;
    auto r=std::from_chars(v.data(),v.data()+digits,n,16);
    return r.ptr==v.data()+digits ? n : fallback;
}
static D2D1_COLOR_F ink(View h,View col,View alpha){
    unsigned bgr=hex(tag(h,col),6);
    // Match gpu-next's sRGB UI transfer on the SDR 2.2 desktop. The
    // composition surface bypasses the player's normal transfer pass.
    struct Transfer {
        float channel[256]{};
        Transfer(){
            for(int i=0;i<256;++i){
                float v=i/255.f;
                channel[i]=powf(v<=.04045f?v/12.92f:powf((v+.055f)/1.055f,2.4f),1.f/2.2f);
            }
        }
    };
    static const Transfer lut;
    return D2D1::ColorF(lut.channel[bgr&255],lut.channel[(bgr>>8)&255],
        lut.channel[(bgr>>16)&255],1.f-hex(tag(h,alpha),2)/255.f);
}
static std::wstring wide(View text){
    std::wstring out(text.size(),0);
    int n=MultiByteToWideChar(CP_UTF8,0,text.data(),int(text.size()),out.data(),int(out.size()));
    out.resize(n);return out;
}
struct Label {
    ComPtr<IDWriteTextLayout> text;
    float w{},h{};
};
struct Canvas {
    ComPtr<IDCompositionVisual2> plane;
    ComPtr<IDCompositionSurface> surface;
    ComPtr<ID2D1DeviceContext> dc;
    ComPtr<ID2D1Bitmap1> bitmap;
    // Record only changing foreground labels. The existing transition
    // bitmap holds the stationary page, with no third full-size texture.
    ComPtr<ID2D1CommandList> captions;
    std::string retained;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFontCollection1> fonts;
    std::unordered_map<std::string,Label> labels;
    std::unordered_map<std::string,ComPtr<IDWriteTextFormat>> formats;
    std::unordered_map<std::string,float> widths;
    std::string scratchKey,formatKey;
    int width{},height{},logicalW{},logicalH{};
    float sx{},sy{};
    bool shown{};
    HRESULT init(Menu& m,const wchar_t* path){
        if(!path) return E_INVALIDARG;
        CHECK(load_font(m,path));
        ComPtr<IDWriteFontSetBuilder> builder;
        CHECK(m.fonts->CreateFontSetBuilder(&builder));
        std::wstring base(path);base.resize(base.find_last_of(L"\\/")+1);
        WIN32_FIND_DATAW info{};
        HANDLE search=FindFirstFileW((base+L"*.ttf").c_str(),&info);
        if(search!=INVALID_HANDLE_VALUE){
            int count=0;
            do{
                if(info.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)) continue;
                ComPtr<IDWriteFontFaceReference> file;
                if(SUCCEEDED(m.fonts->CreateFontFaceReference((base+info.cFileName).c_str(),nullptr,0,DWRITE_FONT_SIMULATIONS_NONE,&file)))
                    builder->AddFontFaceReference(file.Get());
            }while(++count<128 && FindNextFileW(search,&info));
            FindClose(search);
        }
        ComPtr<IDWriteFontSet> set;
        CHECK(builder->CreateFontSet(&set));
        CHECK(m.fonts->CreateFontCollectionFromFontSet(set.Get(),&fonts));
        CHECK(m.device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&dc));
        dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
        dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        // Neutral grayscale coverage avoids ClearType contrast boosts on
        // transparent surfaces and keeps small labels close to FreeType.
        ComPtr<IDWriteRenderingParams2> rendering;
        if(SUCCEEDED(m.fonts->CreateCustomRenderingParams(1.f,0.f,0.f,0.f,DWRITE_PIXEL_GEOMETRY_FLAT,
            DWRITE_RENDERING_MODE_NATURAL_SYMMETRIC,DWRITE_GRID_FIT_MODE_DISABLED,&rendering)))
            dc->SetTextRenderingParams(rendering.Get());
        dc->GetFactory(&factory);
        CHECK(dc->CreateSolidColorBrush(D2D1::ColorF(0u),&brush));
        plane=m.scene; // Content sits below transition layers and the artwork subtree.
        return S_OK;
    }
    HRESULT resize(Menu& m,int sw,int sh,int lw,int lh){
        const float nsx=float(sw)/lw,nsy=float(sh)/lh;
        if(width==sw && height==sh && logicalW==lw && logicalH==lh && sx==nsx && sy==nsy) return S_OK;
        surface.Reset();bitmap.Reset();labels.clear();formats.clear();widths.clear();retained.clear();captions.Reset();
        width=0;height=0;logicalW=0;logicalH=0;shown=false;
        sx=nsx;sy=nsy;
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED));
        CHECK(dc->CreateBitmap(D2D1::SizeU(sw,sh),nullptr,0,props,&bitmap));
        CHECK(m.desktop->CreateSurface(sw,sh,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
        width=sw;height=sh;logicalW=lw;logicalH=lh;
        return S_OK;
    }
    HRESULT drawPath(View h,View path,float x,float y){
        float k=h.find("\\p7")==View::npos?1.f:1.f/64;
        brush->SetColor(ink(h,"\\1c&H","\\1a&H"));
        // Most events (including multi-subpath bevel rims) are axis-aligned
        // rectangular bands. Keep them off the COM geometry heap.
        if(path.substr(0,2)=="m "){
            auto v=path;
            D2D1_RECT_F rects[8];
            int count=0;
            bool ok=true;
            while(!v.empty() && count<8){
                while(!v.empty() && v.front()==' ') v.remove_prefix(1);
                if(v.empty()) break;
                if(v.substr(0,2)!="m "){ok=false;break;}
                v.remove_prefix(2);
                int a=number(v),b=number(v);
                if(v.substr(0,3)!=" l "){ok=false;break;}
                v.remove_prefix(3);
                int c=number(v),d=number(v),e=number(v),f=number(v),g=number(v),i=number(v);
                if(!(b==d && c==e && f==i && a==g && c>a && f>b)){ok=false;break;}
                rects[count++]=D2D1::RectF((x+a*k)*sx,(y+b*k)*sy,(x+c*k)*sx,(y+f*k)*sy);
            }
            while(!v.empty() && v.front()==' ') v.remove_prefix(1);
            if(ok && v.empty() && count>0){
                for(int r=0;r<count;++r) dc->FillRectangle(rects[r],brush.Get());
                return S_OK;
            }
        }
        ComPtr<ID2D1PathGeometry> geometry;
        ComPtr<ID2D1GeometrySink> sink;
        CHECK(factory->CreatePathGeometry(&geometry));
        CHECK(geometry->Open(&sink));
        sink->SetFillMode(D2D1_FILL_MODE_WINDING);
        bool open=false;char cmd=0;
        auto point=[&](){int a=number(path),b=number(path);return D2D1::Point2F((x+a*k)*sx,(y+b*k)*sy);};
        while(!path.empty()){
            if(path.front()==' '){path.remove_prefix(1);continue;}
            if(path.front()=='m'||path.front()=='l'||path.front()=='b'){cmd=path.front();path.remove_prefix(1);}
            auto remaining=path.size();
            auto p=point();
            if(path.size()==remaining) return E_INVALIDARG;
            if(cmd=='m'){
                if(open) sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                sink->BeginFigure(p,D2D1_FIGURE_BEGIN_FILLED);open=true;cmd='l';
            }else if(!open) return E_INVALIDARG;
            else if(cmd=='l') sink->AddLine(p);
            else if(cmd=='b'){auto q=point();auto r=point();sink->AddBezier(D2D1::BezierSegment(p,q,r));}
            else return E_INVALIDARG;
        }
        if(open) sink->EndFigure(D2D1_FIGURE_END_CLOSED);
        CHECK(sink->Close());
        dc->FillGeometry(geometry.Get(),brush.Get());
        return S_OK;
    }

    HRESULT getFormat(Menu& m,View family,int fs,bool bold,IDWriteTextFormat** out){
        formatKey.clear();
        formatKey.append(family.data(),family.size());
        formatKey.push_back('\0');
        formatKey+=std::to_string(fs);
        formatKey.push_back(bold?'B':'R');
        auto fit=formats.find(formatKey);
        if(fit!=formats.end()){*out=fit->second.Get();return S_OK;}
        if(formats.size()>=256) formats.clear();
        auto face=wide(family);
        auto weight=bold?DWRITE_FONT_WEIGHT_BOLD:DWRITE_FONT_WEIGHT_NORMAL;
        for(auto suffix:{L" Thin",L" Light",L" Medium",L" SemiBold"}){
            auto len=wcslen(suffix);
            if(face.size()>len && face.compare(face.size()-len,len,suffix)==0){
                if(!bold) weight=suffix[1]=='T'?DWRITE_FONT_WEIGHT_THIN:suffix[1]=='L'?DWRITE_FONT_WEIGHT_LIGHT:
                    suffix[1]=='M'?DWRITE_FONT_WEIGHT_MEDIUM:DWRITE_FONT_WEIGHT_SEMI_BOLD;
                face.resize(face.size()-len);break;
            }
        }
        ComPtr<IDWriteFontCollection> collection=fonts;
        UINT32 index=0;BOOL exists=FALSE;
        CHECK(collection->FindFamilyName(face.c_str(),&index,&exists));
        if(!exists){
            collection.Reset();CHECK(m.fonts->GetSystemFontCollection(&collection));
            CHECK(collection->FindFamilyName(face.c_str(),&index,&exists));
        }
        float scale=.72f,baseline=0;
        if(exists){
            ComPtr<IDWriteFontFamily> fam;ComPtr<IDWriteFont> font;
            CHECK(collection->GetFontFamily(index,&fam));
            CHECK(fam->GetFirstMatchingFont(weight,DWRITE_FONT_STRETCH_NORMAL,DWRITE_FONT_STYLE_NORMAL,&font));
            DWRITE_FONT_METRICS metrics{};font->GetMetrics(&metrics);
            const auto lineUnits=metrics.ascent+metrics.descent;
            if(lineUnits){
                scale=float(metrics.designUnitsPerEm)/lineUnits;
                baseline=fs*sy*metrics.ascent/lineUnits;
            }
        }
        ComPtr<IDWriteTextFormat> format;
        CHECK(m.fonts->CreateTextFormat(face.c_str(),collection.Get(),weight,DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,std::max(1.f,fs*sy*scale),L"",&format));
        // ASS positions a single line by its ascender and descender.
        // DirectWrite's default line gap otherwise moves top-aligned labels.
        if(baseline>0) CHECK(format->SetLineSpacing(DWRITE_LINE_SPACING_METHOD_UNIFORM,fs*sy,baseline));
        CHECK(format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP));
        auto ins=formats.emplace(formatKey,std::move(format)).first;
        *out=ins->second.Get();
        return S_OK;
    }

    void buildTextKey(View family,int fs,bool bold,View text){
        scratchKey.clear();
        scratchKey.reserve(family.size()+text.size()+16);
        scratchKey.append(family.data(),family.size());
        scratchKey.push_back('\0');
        scratchKey+=std::to_string(fs);
        scratchKey.push_back(bold?'B':'R');
        scratchKey.append(text.data(),text.size());
    }

    HRESULT measureText(Menu& m,View family,int fs,bool bold,View text,float& outWidth){
        if(text.empty()){outWidth=0;return S_OK;}
        if(family.size()>256 || text.size()>16384) return E_INVALIDARG;
        buildTextKey(family,fs,bold,text);
        auto lit=labels.find(scratchKey);
        if(lit!=labels.end()){outWidth=lit->second.w/sx;return S_OK;}
        auto wit=widths.find(scratchKey);
        if(wit!=widths.end()){outWidth=wit->second/sx;return S_OK;}
        IDWriteTextFormat* format=nullptr;
        CHECK(getFormat(m,family,fs,bold,&format));
        auto content=wide(text);
        Label l;
        CHECK(m.fonts->CreateTextLayout(content.data(),UINT32(content.size()),format,65536,4096,&l.text));
        DWRITE_TEXT_METRICS metrics{};CHECK(l.text->GetMetrics(&metrics));
        l.w=metrics.widthIncludingTrailingWhitespace;l.h=metrics.height;
        if(labels.size()>=2048) labels.clear();
        labels.emplace(scratchKey,std::move(l));
        outWidth=metrics.widthIncludingTrailingWhitespace/sx;
        return S_OK;
    }

    HRESULT drawText(Menu& m,View h,View text,float x,float y){
        if(text.empty()) return S_OK;
        auto name=tag(h,"\\fn");
        auto n=name.find("\\fs");
        if(n==View::npos || n>256 || text.size()>16384) return E_INVALIDARG;
        auto size=tag(name,"\\fs");
        int fs=number(size);
        bool bold=value(tag(size,"\\b"))!=0;
        auto family=name.substr(0,n);
        buildTextKey(family,fs,bold,text);
        auto it=labels.find(scratchKey);
        if(it==labels.end()){
            if(labels.size()>=2048) labels.clear();
            Label l;
            IDWriteTextFormat* format=nullptr;
            CHECK(getFormat(m,family,fs,bold,&format));
            auto content=wide(text);
            CHECK(m.fonts->CreateTextLayout(content.data(),UINT32(content.size()),format,65536,4096,&l.text));
            DWRITE_TEXT_METRICS metrics{};CHECK(l.text->GetMetrics(&metrics));
            l.w=metrics.widthIncludingTrailingWhitespace;l.h=metrics.height;
            it=labels.emplace(scratchKey,std::move(l)).first;
        }
        auto& l=it->second;
        int align=value(tag(h,"\\an"),7)-1;
        float left=x*sx-l.w*(align%3)*.5f,top=y*sy-l.h*(2-align/3)*.5f;
        auto clip=tag(h,"\\clip(");
        if(!clip.empty()){
            int a=number(clip),b=number(clip),c=number(clip),d=number(clip);
            if(c<=a || d<=b) return S_OK;
            dc->PushAxisAlignedClip(D2D1::RectF(a*sx,b*sy,c*sx,d*sy),D2D1_ANTIALIAS_MODE_ALIASED);
        }
        auto draw=[&](float dx,float dy,D2D1_COLOR_F color){
            brush->SetColor(color);
            dc->DrawTextLayout(D2D1::Point2F(left+dx,top+dy),l.text.Get(),brush.Get(),D2D1_DRAW_TEXT_OPTIONS_NO_SNAP);
        };
        if(!tag(h,"\\4c&H").empty()) draw(0,.85f*sy,ink(h,"\\4c&H","\\4a&H"));
        if(!tag(h,"\\3c&H").empty()){
            auto color=ink(h,"\\3c&H","\\3a&H");
            // The initial bord0 reset can be overridden later in the event.
            float radius=.45f;
            auto pos=h.rfind("\\bord");
            if(pos!=View::npos){
                auto spec=h.substr(pos+5);
                int whole=number(spec,0);
                radius=float(whole);
                float place=.1f;
                if(!spec.empty() && spec.front()=='.'){
                    for(char digit:spec.substr(1)){
                        if(digit<'0'||digit>'9'||place<.00001f) break;
                        radius+=(digit-'0')*place;
                        place*=.1f;
                    }
                }
            }
            if(radius>0 && radius<=16){
                radius*=sy;
                draw(-radius,0,color);draw(radius,0,color);draw(0,-radius,color);draw(0,radius,color);
            }
        }
        draw(0,0,ink(h,"\\1c&H","\\1a&H"));
        if(!clip.empty()) dc->PopAxisAlignedClip();
        return S_OK;
    }
    HRESULT events(Menu& m,View stream){
        while(!stream.empty()){
            auto e=stream.find('\n');
            auto line=stream.substr(0,e);
            stream.remove_prefix(e==View::npos?stream.size():e+1);
            if(line.empty()) continue;
            auto split=line.find('}');
            if(split==View::npos) return E_INVALIDARG;
            auto h=line.substr(0,split);
            auto body=line.substr(split+1);
            auto pos=tag(h,"\\pos(");
            if(pos.empty()) return E_INVALIDARG;
            float x=fnumber(pos),y=fnumber(pos);
            if(h.find("\\fn")!=View::npos){CHECK(drawText(m,h,body,x,y));}
            else if(body.size()>=5 && body.substr(body.size()-5)=="{\\p0}"){
                CHECK(drawPath(h,body.substr(0,body.size()-5),x,y));
            }else return E_INVALIDARG;
        }
        return S_OK;
    }
    HRESULT paint(Menu& m,View base,View front){
        if(retained.empty() || View(retained)!=base){
            retained.clear();
            dc->SetTarget(bitmap.Get());dc->BeginDraw();
            dc->Clear(D2D1::ColorF(0u,0.f));
            HRESULT hr=events(m,base);
            auto ended=dc->EndDraw();dc->SetTarget(nullptr);
            CHECK(hr);CHECK(ended);
            if(!front.empty() && base.size()<=1024*1024) retained.assign(base);
            else retained.clear();
        }
        captions.Reset();
        if(!front.empty()){
            CHECK(dc->CreateCommandList(&captions));
            dc->SetTarget(captions.Get());dc->BeginDraw();
            auto hr=events(m,front);
            auto ended=dc->EndDraw();dc->SetTarget(nullptr);
            CHECK(hr);CHECK(ended);CHECK(captions->Close());
        }
        POINT p{};ComPtr<ID2D1DeviceContext> dst;
        CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&dst),&p));
        dst->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
        dst->Clear(D2D1::ColorF(0u,0.f));
        dst->DrawBitmap(bitmap.Get(),D2D1::RectF(float(p.x),float(p.y),float(p.x+width),float(p.y+height)),
            1.f,D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR);
        if(captions) dst->DrawImage(captions.Get(),D2D1::Point2F(float(p.x),float(p.y)));
        dst.Reset();CHECK(surface->EndDraw());
        CHECK(plane->SetContent(surface.Get()));
        shown=true;m.picturesDirty=true;
        return S_OK;
    }
};
}
API HRESULT km_canvas(int sw,int sh,int lw,int lh,const wchar_t* font,const char* base,unsigned len,const char* front,unsigned len2) try {
    if(!menu) return S_FALSE;
    auto& m=*menu;
    if(!len && !len2){
        if(m.canvas && m.canvas->shown){
            CHECK(m.canvas->plane->SetContent(nullptr));
            m.canvas->shown=false;
            return m.desktop->Commit();
        }
        return S_OK;
    }
    if(lw<1 || lh<1 || sw<1 || sh<1 || sw>8192 || sh>8192 || sw*sh>8847360 ||
        len>16777216 || len2>16777216 || !base || !front) return S_FALSE;
    if(!m.canvas){
        auto c=std::make_shared<canvas::Canvas>();
        CHECK(c->init(m,font));m.canvas=c;
    }
    CHECK(m.canvas->resize(m,sw,sh,lw,lh));
    return m.canvas->paint(m,{base,len},{front,len2});
} catch(...) {return E_OUTOFMEMORY;}

// Reuse the same shaped layout for fitting and rendering. Text is not
// sent to a hidden mpv overlay on this path.
API float km_width(int sw,int sh,int lw,int lh,const wchar_t* font,const char* family,
                   const char* text,int size,int bold) try {
    if(!menu || sw<=0 || sh<=0 || lw<=0 || lh<=0 || size<=0 || !family || !text) return -1;
    auto& m=*menu;
    if(!m.canvas){
        auto c=std::make_shared<canvas::Canvas>();
        if(FAILED(c->init(m,font))) return -1;
        m.canvas=c;
    }
    auto& c=*m.canvas;
    if(c.sx!=float(sw)/lw || c.sy!=float(sh)/lh){
        c.labels.clear();c.formats.clear();c.widths.clear();c.sx=float(sw)/lw;c.sy=float(sh)/lh;
    }
    float result=-1;
    if(FAILED(c.measureText(m,family,size,bold!=0,text,result))) return -1;
    return result;
} catch(...) {return -1;}
API HRESULT km_picture(unsigned index,int x,int y,int w,int h,int iw,int ih,int stride,
                       const wchar_t* file,int offset) try {
    if(!menu || !menu->canvas || index>=64) return S_FALSE;
    auto& m=*menu;
    auto& slot=m.pictures[index];
    if(!file){
        if(slot.visual){CHECK(m.root->RemoveVisual(slot.visual.Get()));slot={};m.picturesDirty=true;}
        return S_OK;
    }
    if(w<1||h<1||iw<1||ih<1||iw>4096||ih>4096||stride<iw*4||stride>65536||
       stride*ih>33554432||w>4096||h>4096||w*h>4194304||offset<0) return S_FALSE;
    const size_t need=size_t(stride)*ih;
    if(m.picScratch.size()<need) m.picScratch.resize(need);
    auto* bytes=m.picScratch.data();
    FILE* f=nullptr;_wfopen_s(&f,file,L"rb");
    if(!f) return S_FALSE;
    bool ok=fseek(f,offset,SEEK_SET)==0;
    if(ok && stride==iw*4){
        ok=fread(bytes,4,size_t(iw)*ih,f)==size_t(iw)*ih;
    }else{
        for(int row=0;ok && row<ih;++row){
            ok=fread(bytes+size_t(stride)*row,4,iw,f)==size_t(iw);
            if(stride>iw*4 && row+1<ih)ok=ok && fseek(f,stride-iw*4,SEEK_CUR)==0;
        }
    }
    fclose(f);
    if(!ok) return S_FALSE;
    bool created=false;
    if(!slot.surface || slot.w!=w || slot.h!=h){
        slot.surface.Reset();
        CHECK(m.desktop->CreateSurface(w,h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&slot.surface));
        slot.w=w;slot.h=h;created=true;
    }
    POINT p{};ComPtr<ID2D1DeviceContext> dc;
    CHECK(slot.surface->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&p));
    auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED));
    ComPtr<ID2D1Bitmap1> bitmap;
    auto hr=dc->CreateBitmap(D2D1::SizeU(iw,ih),bytes,stride,props,&bitmap);
    if(SUCCEEDED(hr)){
        dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
        dc->Clear(D2D1::ColorF(0u,0.f));
        dc->DrawBitmap(bitmap.Get(),D2D1::RectF(float(p.x),float(p.y),float(p.x+w),float(p.y+h)),1.f,
            D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC);
    }
    dc.Reset();CHECK(slot.surface->EndDraw());CHECK(hr);
    if(!slot.visual){
        CHECK(m.desktop->CreateVisual(&slot.visual));CHECK(m.root->AddVisual(slot.visual.Get(),TRUE,nullptr));
        created=true;
    }
    if(created) CHECK(slot.visual->SetContent(slot.surface.Get()));
    CHECK(slot.visual->SetOffsetX(float(x)));CHECK(slot.visual->SetOffsetY(float(y)));
    m.picturesDirty=true;return S_OK;
} catch(...) {return E_OUTOFMEMORY;}
API HRESULT km_pictures_end(){
    if(!menu || !menu->picturesDirty) return S_OK;
    menu->picturesDirty=false;return menu->desktop->Commit();
}
