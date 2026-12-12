static HRESULT load_font(Menu& m,const wchar_t* path) {
    if(m.bundled) return S_OK;
    if(!m.fonts) CHECK(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED,__uuidof(IDWriteFactory3),
        reinterpret_cast<IUnknown**>(m.fonts.GetAddressOf())));
    ComPtr<IDWriteFontFaceReference> file;
    CHECK(m.fonts->CreateFontFaceReference(path,nullptr,0,DWRITE_FONT_SIMULATIONS_NONE,&file));
    ComPtr<IDWriteFontSetBuilder> builder;
    CHECK(m.fonts->CreateFontSetBuilder(&builder));
    CHECK(builder->AddFontFaceReference(file.Get()));
    // Load the packaged metadata font if present, without installing it.
    wchar_t other[1024]{};
    if(wcslen(path)<980) {
        wcscpy_s(other,path);
        auto tail=wcsrchr(other,L'\\');
        if(tail) {
            wcscpy_s(tail+1,1024-(tail+1-other),L"IBMPlexSans-Regular.ttf");
            ComPtr<IDWriteFontFaceReference> tech;
            if(SUCCEEDED(m.fonts->CreateFontFaceReference(other,nullptr,0,DWRITE_FONT_SIMULATIONS_NONE,&tech)))
                builder->AddFontFaceReference(tech.Get());
        }
    }
    ComPtr<IDWriteFontSet> set;
    CHECK(builder->CreateFontSet(&set));
    return m.fonts->CreateFontCollectionFromFontSet(set.Get(),&m.bundled);
}
API HRESULT km_panels_end(int clear) {
    if(!menu) return S_OK;
    auto& m=*menu;
    for(auto& cell:m.cells) {
        if(cell.shown && (clear || !cell.live)) {
            CHECK(m.root->RemoveVisual(cell.visual.Get()));
            cell.shown=false;m.panelDirty=true;
        }
        if(clear || !cell.live) {
            m.cellBytes-=cell.bytes;
            cell=Cell{};
        } else cell.live=false;
    }
    if(!m.panelDirty) return S_OK;
    m.panelDirty=false;
    return m.desktop->Commit();
}
