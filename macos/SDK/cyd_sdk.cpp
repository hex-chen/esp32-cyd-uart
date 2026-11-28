#include "cyd_sdk.h"
CydApi *cyd_api = nullptr;
extern "C" void cyd_bind(CydApi *api) { cyd_api = api; }
