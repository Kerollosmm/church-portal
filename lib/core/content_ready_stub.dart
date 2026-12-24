void dispatchContentReady() {}

void publishBuildCommit(String commit) {}

void afterIdle(void Function() f) => f();

void yieldIdle(void Function() f) => f();
void afterDeferredIdle(void Function() f) => f();

void cap(Duration after, void Function() f) {}

void cancelCap() {}
