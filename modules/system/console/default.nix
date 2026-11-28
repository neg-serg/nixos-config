# Console stack: kmscon on the autovt VTs and the per-TTY log viewers.
{ neg, ... }:
{
  imports = neg.importDir { dir = ./.; };
}
