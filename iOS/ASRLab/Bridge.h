#pragma once
#include <stdint.h>
typedef struct EMRecognition EMRecognition;
EMRecognition *EMCreate(void);
void EMAbort(EMRecognition *job);
void EMRelease(EMRecognition *job);
int EMRun(EMRecognition *job, const char *model, const char *file);
const char *EMText(const EMRecognition *job, int index);
int EMStart(const EMRecognition *job, int index);
int EMEnd(const EMRecognition *job, int index);
