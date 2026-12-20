void dispatchContentReady() {}

void publishBuildCommit(String commit) {}

void afterIdle(void Function() f) => f();

void cap(Duration after, void Function() f) {}

void cancelCap() {}
