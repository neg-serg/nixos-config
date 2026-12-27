{ neg, ... }:
{
  imports = neg.importDir { dir = ./.; };

  environment.systemPackages = [

  ];

  environment.variables.EZA_COLORS = "da=03:uu=01:gu=0:ur=0:uw=03:ux=04;38;5;24:gr=0:gx=01;38;5;24:tx=01;38;5;24;ur=00;ue=00:tr=00:tw=00:tx=00";

  # JSON colouring: null:false:true:numbers:strings:arrays:objects
  environment.variables.JQ_COLORS = "1;30:0;37:0;37:0;37:0;37:0;32:1;39:1;39";
}
