// Disable LeakSanitizer for every fuzz target (SPEC §6.2 item 15); ASan and UBSan stay active.
extern "C" int __lsan_is_turned_off() { return 1; }
