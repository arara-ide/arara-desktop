#pragma once

static inline int control_state(int defunct, int busy, int enabled, int sensitive) {
  if (defunct)
    return -1;
  return !busy && (enabled || sensitive);
}
