# États instantanés du CD-i

L’inventaire part du cœur **1.0** et d’une partie avec le décodeur MPEG au repos. Le premier banc exerce les commandes de capture et de restauration du pont openFPGA avec un état synthétique.

## État à restaurer

| Bloc | État à inventorier pour la capture |
| --- | --- |
| 68070 et bus | Registres du TG68K, PC et registre d’état. Inclure les registres de périphériques du 68070, les minuteries, les interruptions, le DMA et les données série en attente. Choisir le point de capture selon l’état du bus et de la micro-instruction. |
| SDRAM et ROM | Conserver les deux banques de RAM du CD-i. Vérifier aussi la RAM visible dans l’espace DVC même au repos. Les ROM peuvent être chargées par la procédure habituelle. Identifier les ROM attendues et prendre en compte l’état de la modification du BIOS utilisée par Autoplay. |
| MCD212 et affichage | Registres et palette, position dans l’image et parité du champ, pointeurs des listes vidéo et état nécessaire pour reprendre le décodage des lignes. Un point de capture choisi à une frontière vidéo peut réduire les tampons à exporter. |
| CDIC et audio | RAM interne de 16 Kio, commandes, interruptions, état du DMA, pointeurs des tampons et phase de lecture des secteurs. Conserver l’état du décodeur ADPCM et les échantillons encore utiles à la reprise. |
| Disque côté openFPGA | Identité du disque actuellement actif, piste, secteur et phase de lecture. Terminer la requête en cours avant la capture. Le cache de secteurs peut être relu depuis le disque si sa reconstruction remet les mêmes données à disposition au bon moment. |
| SLAVE, servo et commandes | Registres et RAM du 68HC05, état du lien série, requêtes du servo et données de pointage en attente. |
| NVRAM et horloge | Traiter séparément l’image de mémoire vue par le jeu, les fichiers `.nvr` sur la carte et la date fournie au démarrage. Définir le comportement attendu si une reprise précède une sauvegarde interne plus récente. |

Les points d’entrée se trouvent dans le [68070](../../src/fpga/cdi/scc68070.sv), le [TG68K](../../src/fpga/cdi/tg68k/TG68KdotC_Kernel.vhd), le [MCD212](../../src/fpga/cdi/mcd212.sv), le [CDIC](../../src/fpga/cdi/cdic.sv), le [SLAVE](../../src/fpga/cdi/uc_68hc05.sv) et la [gestion du disque](../../src/fpga/core/cdi_pocket_disc.sv).

Dans le cœur actuel, désactiver `run` déclenche un reset CD-i et réinitialise des éléments de la lecture du disque. La capture devra donc disposer de son propre signal de pause et donner accès à la SDRAM pendant que la machine est figée. Le rafraîchissement SDRAM et le pont openFPGA doivent continuer à fonctionner. [Commande de reset et accès SDRAM](../../src/fpga/core/cdi_pocket_system.sv) · [État de lecture du disque](../../src/fpga/core/cdi_pocket_disc.sv)

## Prototype du transfert openFPGA

Le banc utilise le module `core_bridge_cmd` du projet. Il simule les commandes `0x00A0` et `0x00A4`, relève l’adresse et la taille de l’image et vérifie les réponses pendant et après le transfert. L’image de test contient six mots de 32 bits, dont un PC, un mot de RAM et une position de disque synthétiques. Le banc restaure cet état, retrouve le même résultat au pas suivant et vérifie qu’une image tronquée, une autre version ou un autre disque laissent le modèle dans son état courant. [Banc Verilator](../../sim/cdi_pocket_savestate_transport_tb.sv) · [Protocole openFPGA](https://www.analogue.co/developer/docs/openfpga/host-target-commands#0x00a0)

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_transport_tb --Mdir "$cdi_sim" \
  sim/cdi_pocket_savestate_transport_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/core_bridge_cmd.v src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_transport_tb"
```

## Prototype de pause du processeur

Le banc GHDL exécute le vrai TG68K du projet avec un petit programme 68070 et une mémoire à réponse différée. Il demande une pause pendant une lecture, pendant une écriture et entre deux transactions. Dans chaque cas, la transaction déjà lancée se termine une seule fois et la pause bloque les nouvelles requêtes via `clkena_in`. Après la reprise, les **90 premières transactions** concordent avec l’exécution continue, y compris les écritures et le contenu final de la RAM. Le banc vérifie aussi que le PC, `D0` et le mot de RAM restent stables pendant la pause. [Banc GHDL](../../sim/cdi_pocket_savestate_cpu_pause_tb.vhd)

Le modèle de mémoire et l’arbitrage de pause du processeur vivent dans le banc. Le point de capture commun au 68070, au CDIC, à la vidéo et à l’audio reste à établir.

Depuis la racine du projet, exécuter sous Bash avec GHDL.

```bash
(
  set -e
  cdi_src=$PWD
  cdi_cpu="$cdi_src/src/fpga/cdi/tg68k"
  cdi_sim=$(mktemp -d)
  cd "$cdi_sim"
  ghdl -a --std=08 -fsynopsys "$cdi_cpu/TG68K_Pack.vhd" "$cdi_cpu/TG68K_ALU.vhd" \
    "$cdi_cpu/TG68KdotC_Kernel.vhd" "$cdi_cpu/tg68dotc_verilog_wrapper.vhd" \
    "$cdi_src/sim/cdi_pocket_savestate_cpu_pause_tb.vhd"
  ghdl -e --std=08 -fsynopsys cdi_pocket_savestate_cpu_pause_tb
  ghdl -r --std=08 -fsynopsys cdi_pocket_savestate_cpu_pause_tb --assert-level=error --ieee-asserts=disable-at-0
)
```

## Accès à la SDRAM pendant la pause

Le [séquenceur](../../src/fpga/core/cdi_savestate_pause.sv) attend le CPU, le DMA et les commandes du CDIC. Il demande ensuite au lecteur de finir ses accès et attend la publication du dernier secteur par le CDIC. Il demande alors l’arrêt de la vidéo et de l’audio et attend leur acquittement ainsi que la fin des accès SDRAM. Durant la pause, le rafraîchissement a priorité sur la lecture ou l’écriture de l’état. Si la pause est levée pendant une écriture, le module attend sa fin avant de rendre la mémoire au cœur.

Le banc combine le pont openFPGA et le contrôleur SDRAM du projet avec un hôte et une puce SDRAM simulés. Il retarde la réponse à une commande de lecture `0x0180`, puis vérifie que la capture attend aussi la fin d’un accès SDRAM lancé au même moment. Il relit quatre mots, observe les commandes de rafraîchissement sur le bus et vérifie qu’une écriture de restauration aboutit avant la reprise. [Banc Verilator](../../sim/cdi_pocket_savestate_sdram_tb.sv)

Le banc simule les acquittements du CPU, du CDIC, du cache disque, de la vidéo et de l’audio. Le pont et les horloges mémoire restent actifs pendant ces opérations.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_sdram_tb --Mdir "$cdi_sim" \
  sim/cdi_pocket_savestate_sdram_tb.sv sim/cdi_bios_loader_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/cdi_savestate_pause.sv src/fpga/core/cdi_pocket_sdram.sv \
  src/fpga/core/core_bridge_cmd.v src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_sdram_tb"
```

## Fin des transferts du lecteur et du CDIC

Le lecteur bloque le lancement d’une nouvelle lecture du cache ou d’un nouveau secteur dès la demande de pause. Il acquitte la pause après avoir traité la réponse de l’hôte et livré les 1 284 mots du secteur en cours. Le banc simule l’hôte Pocket, contrôle le contenu du secteur et de son sous-canal Q, puis vérifie que la reprise livre le secteur suivant. [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv)

Le CDIC signale que son DMA est au repos après la fin du transfert et la libération du bus. Le banc arme le DMA par le registre du CDIC, retarde l’octroi du bus, transfère deux mots puis relit ces mots et l’adresse finale. L’arbitre du 68070 est simulé. [Banc du CDIC](../../sim/cdi_pocket_savestate_cdic_tb.sv)

Le même banc vérifie qu’une commande de lecture déjà écrite dans le CDIC déclenche sa demande de déplacement avant d’acquitter la pause. Il envoie un secteur Mode 1 de 1 284 mots et relit ses horodatages et un mot de données. L’acquittement final arrive au tick qui publie le tampon et l’interruption du CDIC.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_disc_tb --Mdir "$cdi_sim/disc" \
  sim/cdi_pocket_disc_tb.sv src/fpga/core/cdi_pocket_disc.sv src/fpga/core/cdi_disc_path.sv \
  src/fpga/core/cdi_cue.sv src/fpga/apf/common.v
"$cdi_sim/disc/Vcdi_pocket_disc_tb"

cdi_rtl=src/fpga/cdi
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_savestate_cdic_tb \
  --Mdir "$cdi_sim/cdic" -I"$cdi_rtl" sim/cdi_pocket_savestate_cdic_tb.sv \
  "$cdi_rtl/cdic.sv" "$cdi_rtl/audioplayer.sv" "$cdi_rtl/audiodecoder.sv" "$cdi_rtl/audiofifo.sv"
"$cdi_sim/cdic/Vcdi_pocket_savestate_cdic_tb"
```

## Pause sur le bus du SCC68070

Le SCC68070 laisse aboutir une lecture ou une écriture présentée au bus avant de bloquer le TG68K. Il masque ensuite les signaux de sélection des périphériques externes et internes, ainsi que l’acquittement d’interruption. L’arbitre DMA reste actif. Le [banc mixte GHDL et Verilator](../../sim/cdi_pocket_savestate_scc68070_tb.sv) utilise le TG68K, le SCC68070 et le CDIC du projet avec une mémoire à réponse différée. Il demande la pause pendant une lecture, une écriture et l’écriture qui déclenche un DMA. Le CDIC transfère deux mots pendant la pause dans ce dernier scénario. Après chaque reprise, les 90 accès comparés concordent avec l’exécution continue, y compris avec l’horloge directe du TG68K utilisée par Quartus.

Le séquenceur utilise les acquittements du SCC68070 et du CDIC dans ce banc. Les acquittements du lecteur, de la vidéo et de l’audio y sont simulés. Le cœur principal maintient la demande de pause inactive.

Depuis la racine du projet, exécuter sous Bash avec GHDL et Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
cdi_cpu="$cdi_rtl/tg68k"
ghdl --synth --std=08 -fsynopsys --out=verilog \
  "$cdi_cpu/TG68K_Pack.vhd" "$cdi_cpu/TG68K_ALU.vhd" "$cdi_cpu/TG68KdotC_Kernel.vhd" \
  "$cdi_cpu/tg68dotc_verilog_wrapper.vhd" -e tg68kdotc_verilog_wrapper > "$cdi_sim/tg68k.v"
verilator --binary --timing -UVERILATOR -Wno-fatal --top-module cdi_pocket_savestate_scc68070_tb \
  --Mdir "$cdi_sim/obj" -I"$cdi_rtl" sim/cdi_pocket_savestate_scc68070_tb.sv \
  src/fpga/core/cdi_savestate_pause.sv "$cdi_sim/tg68k.v" \
  "$cdi_rtl/scc68070.sv" "$cdi_rtl/cdic.sv" "$cdi_rtl/audioplayer.sv" \
  "$cdi_rtl/audiodecoder.sv" "$cdi_rtl/audiofifo.sv" "$cdi_rtl/cdi_dvc_audio_prefetch.sv" \
  "$cdi_rtl/uart_rx.v" "$cdi_rtl/uart_tx.v"
"$cdi_sim/obj/Vcdi_pocket_savestate_scc68070_tb"
```

## Pause vidéo et audio

Le MCD212 attend le retour vertical, la stabilisation du mode vidéo et la fin de la rafale SDRAM. Il fige alors le rendu et l’audio CD-i sur le même cycle. Les compteurs de balayage continuent, ainsi que la synchronisation vidéo, le rafraîchissement SDRAM et la sortie I²S. La Pocket reçoit des trames sombres et des échantillons nuls pendant l’arrêt. À la reprise, le séquenceur maintient le CPU et le lecteur en pause jusqu’au retour à la position de balayage enregistrée.

Le [banc Verilator](../../sim/cdi_pocket_savestate_av_tb.sv) demande la pause pendant une lecture vidéo, puis vérifie la reprise de la couleur affichée et la séquence CD-DA par comparaison avec une lecture continue. Il relie le MCD212 et le lecteur audio CD-i aux sorties du projet et simule la SDRAM et les cadences d’échantillonnage. Il exécute les scénarios PAL progressif et NTSC entrelacé.

Le prototype fonctionne avec le DVC désactivé. Les cadences du CDIC continuent pendant la pause et leur phase exacte reste à traiter pour la restauration.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_savestate_av_tb \
  --Mdir "$cdi_sim" -I"$cdi_rtl" sim/cdi_pocket_savestate_av_tb.sv \
  src/fpga/core/{cdi_pocket_pause_control,cdi_savestate_pause}.sv \
  "$cdi_rtl"/{mcd212,video_timing,ica_dca_ctrl,display_file_reader,clut_rle,delta_yuv_decoder}.sv \
  "$cdi_rtl"/{audioplayer,audiodecoder,audiofifo}.sv \
  src/fpga/core/cdi_pocket_{video,audio}.sv src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_av_tb"
"$cdi_sim/Vcdi_pocket_savestate_av_tb" +NTSC_INTERLACED
```

## Raccordement au cœur Pocket

Le [contrôleur de pause](../../src/fpga/core/cdi_pocket_pause_control.sv) transmet la demande du pont openFPGA au séquenceur. Il garde le lecteur et le 68070 en pause jusqu’à la fin de la reprise vidéo. Quand la séquence prend la SDRAM, elle y laisse passer les commandes de rafraîchissement. Le transfert des mémoires reste à ajouter.

Un changement de région ou de disque annule la demande. Le cœur applique la nouvelle région et la dernière sélection de disque après la reprise. Le lecteur bloque les nouvelles lectures de l’ancien disque et écarte une réponse de cache reçue pendant le changement. Les notifications du BIN associé à un CUE peuvent passer pour terminer une ouverture déjà engagée. Les bancs vérifient l’annulation pendant un accès mémoire, l’attente du rafraîchissement, une annulation avant la prise en compte de la pause et la commande APF Reset Enter. [Banc du pont et du séquenceur](../../sim/cdi_pocket_pause_control_tb.sv) · [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv)

La pause est accessible dans une compilation de diagnostic avec la macro `CDI_POCKET_PAUSE_DIAGNOSTIC=1` et le DVC désactivé. Au registre `0x14000014`, le bit 0 commande la pause, le bit 1 indique que la transition est en cours ou que le cœur est arrêté, et le bit 2 indique que le point de pause est atteint. Après une annulation, attendre que le bit 1 retombe et écrire zéro avant une nouvelle demande. La version ordinaire n’expose pas ce registre et annonce les Save States comme indisponibles.

La validation de la pause sur la Pocket et la sauvegarde des données restent à faire.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_pause_control_tb --Mdir "$cdi_sim" sim/cdi_pocket_pause_control_tb.sv \
  sim/cdi_bios_loader_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/{cdi_pocket_pause_control.sv,cdi_savestate_pause.sv,core_bridge_cmd.v} src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_pause_control_tb"
```

## Pause du SLAVE et des périphériques

Le signal qui fige le rendu et l’audio suspend aussi le SLAVE, le servo, l’afficheur I²C, le pointage et les périphériques du SCC68070. Il conserve la phase du 68HC05, ses interruptions en attente, la lecture synchrone de sa RAM, les échanges SPI et les compteurs série. La date fournie par la Pocket est conservée pendant la pause. Une mise à jour reçue sur le pont est appliquée à la fin de la transition. La phase des cadences du CDIC, issue d’un autre domaine d’horloge, reste à traiter avec le format d’état.

Le [banc du SLAVE](../../sim/cdi_pocket_savestate_slave_tb.sv) exécute un programme synthétique sur le vrai 68HC05. Il demande une pause pendant un échange SPI et vérifie la reprise du servo, du pointage, de la RAM et du temporisateur sur 1 100 cycles comparés. Il suspend aussi une boucle UART au milieu d’un octet et vérifie sa réception. Le [banc SCC68070](../../sim/cdi_pocket_savestate_scc68070_tb.sv) vérifie que le temporisateur et les compteurs UART restent stables et que le préscaler repart de sa phase précédente.

Depuis la racine du projet, exécuter sous Bash avec GHDL et Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
ghdl --synth --std=08 -fsynopsys --out=verilog "$cdi_rtl/6805.vhd" -e UR6805 > "$cdi_sim/slave_cpu.v"
verilator --binary --timing -UVERILATOR -Wno-fatal --top-module cdi_pocket_savestate_slave_tb \
  --Mdir "$cdi_sim/obj" -I"$cdi_rtl" sim/cdi_pocket_savestate_slave_tb.sv "$cdi_sim/slave_cpu.v" \
  "$cdi_rtl"/{uc_68hc05,servo_hle,pointing_device}.sv "$cdi_rtl"/{uart_rx,uart_tx}.v
"$cdi_sim/obj/Vcdi_pocket_savestate_slave_tb"
```
