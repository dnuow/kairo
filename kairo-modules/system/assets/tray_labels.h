/* W is the Windows UTF-16 code-unit type, defined by the including source. */
#ifndef KAIRO_TRAY_LABELS_H
#define KAIRO_TRAY_LABELS_H

#define KAIRO_TRAY_LABEL_COUNT 5

static void kairo_tray_labels(int argc, W **argv, const W **labels)
{
    static const W *fallback[KAIRO_TRAY_LABEL_COUNT] = {
        L"Restore KAIRO", L"Play / pause", L"Previous track",
        L"Next track", L"Exit KAIRO"
    };
    int index;
    for (index = 0; index < KAIRO_TRAY_LABEL_COUNT; ++index) {
        /* Legacy 3/4-argument calls retain the original English menu. */
        const W *label = argc == 9 ? argv[index + 4] : 0;
        labels[index] = label && label[0] ? label : fallback[index];
    }
}

#endif
