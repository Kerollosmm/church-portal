void dispatchContentReady() {}

void afterIdle(void Function() f) => f();

void yieldIdle(void Function() f) => f();

void cap(Duration after, void Function() f) {}

void cancelCap() {}
