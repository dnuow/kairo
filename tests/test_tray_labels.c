/* Pure UTF-16 argument handling; no Windows APIs or GUI are executed. */
#include <assert.h>
#include <stdio.h>
typedef unsigned short W;
#include "../kairo-modules/system/assets/tray_labels.h"

static int same(const W *left, const W *right)
{
    while (*left && *right) {
        if (*left++ != *right++) return 0;
    }
    return *left == *right;
}

int main(void)
{
    const W *labels[KAIRO_TRAY_LABEL_COUNT];
    W *args[9] = {
        L"kairo-tray.exe", L"42", L"C:/Config path/mail", L"C:/Config path/kairo.ico",
        L"KAIROを表示", L"Reproduzir / pausar", L"Previous track / 前の曲",
        L"次の曲 / Next track", L"Sair do KAIRO"
    };
    assert(sizeof(W) == 2 && sizeof(L"a"[0]) == 2);
    for (int argc = 3; argc <= 4; ++argc) {
        kairo_tray_labels(argc, args, labels);
        assert(same(labels[0], L"Restore KAIRO"));
        assert(same(labels[1], L"Play / pause"));
        assert(same(labels[4], L"Exit KAIRO"));
    }
    kairo_tray_labels(9, args, labels);
    for (int index = 0; index < KAIRO_TRAY_LABEL_COUNT; ++index) {
        assert(same(labels[index], args[index + 4]));
    }
    args[4] = L"";
    args[5] = 0;
    kairo_tray_labels(9, args, labels);
    assert(same(labels[0], L"Restore KAIRO"));
    assert(same(labels[1], L"Play / pause"));
    assert(same(labels[2], L"Previous track / 前の曲"));
    /* A supplementary CJK character is passed through as two UTF-16 units. */
    W supplementary[] = {0xD840, 0xDC00, 0};
    args[4] = supplementary;
    kairo_tray_labels(9, args, labels);
    assert(labels[0] == supplementary);
    assert(labels[0][0] == 0xD840 && labels[0][1] == 0xDC00 && labels[0][2] == 0);
    puts("Native tray UTF-16/legacy argument checks passed");
    return 0;
}
