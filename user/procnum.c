#include "kernel/types.h"
#include "kernel/stat.h"
#include "user/user.h"

static void
printnum(int type, char *name)
{
  int n;

  n = procnum(type);
  if(n < 0){
    fprintf(2, "procnum: invalid state %d\n", type);
    exit(1);
  }
  printf("%s: %d\n", name, n);
}

static char*
statename(int type)
{
  if(type == 1)
    return "running";
  if(type == 2)
    return "runnable";
  if(type == 3)
    return "sleeping";
  return "unknown";
}

int
main(int argc, char **argv)
{
  int type;

  if(argc == 1){
    printnum(1, "running");
    printnum(2, "runnable");
    printnum(3, "sleeping");
    exit(0);
  }

  if(argc != 2){
    fprintf(2, "usage: procnum [1|2|3]\n");
    exit(1);
  }

  type = atoi(argv[1]);
  printnum(type, statename(type));

  exit(0);
}
