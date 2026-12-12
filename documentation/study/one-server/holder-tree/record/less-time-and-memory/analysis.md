## base-1 (server)

The changes were written at 108.7 s; the run ended at 156.3 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 69.6 | 2.0 | 2.6 | 8.7 | 1.8 | 1.0 | 187 | 11391 | 782 | 10 | 0 |
| W1 | 80.5 | 11.6 | 12.1 | 17.9 | 11.3 | 10.5 | 1728 | 11391 | 1890 | 10 | 0 |
| W2 | 108.7 | 41.1 | 41.7 | 47.6 | 40.5 | 39.5 | 6687 | 11391 | 5120 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 56.1 | 267.8 | 6845 | 11345 |  | 12.3 | 6.1 | 10 | 0 | 0 | 0 | 494 | 153961 | 692 | 0 |
| B1 | 10.7 | 35.7 | 2167 | 1642 |  | 1.9 | 1.2 | 9 | 2949 | 3 | 0 | 39 | 8234 | 55 | 0 |
| B2 | 27.8 | 122.7 | 4089 | 3300 |  | 6.3 | 3.3 | 10 | 6784 | 316 | 69 | 147 | 22785 | 161 | 0 |
| W0 | 1.8 | 2.2 | 782 | 187 |  | 0.0 | 0.0 | 9 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 11.3 | 35.9 | 1890 | 1728 |  | 1.7 | 1.0 | 9 | 3502 | 28 | 4 | 41 | 9626 | 51 |  |
| W2 | 40.5 | 178.3 | 5120 | 6687 |  | 11.2 | 6.0 | 10 | 13514 | 85 | 2 | 327 | 49755 | 226 |  |

The parts of each worktree, before / after its change (s): W0 6.3 / 6.7, W1 6.3 / 6.4, W2 6.4 / 6.5.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 7007 | 6596 | B1 3815, B2 135, R 6998, W0 940, W1 954, W2 976, driver 9 |
| edit | 5550 | 4711 | B1 142, B2 213, R 194, W0 954, W1 1453, W2 4820, driver 10 |

At rest, when all are ready: the sum of Pss 1166 MB, alone 279 MB; by label, Pss / alone (MB): B1 114 / 1, B2 135 / 1, R 162 / 22, W0 110 / 1, W1 111 / 0, W2 525 / 247, driver 9 / 8.

At rest, at the end: the sum of Pss 1464 MB, alone 556 MB; by label, Pss / alone (MB): B1 132 / 33, B2 213 / 121, R 163 / 37, W0 122 / 17, W1 147 / 51, W2 676 / 288, driver 10 / 9.

Processor time: setup 464 s, edit 242 s. Peak of the control groups: {'server': 6975} MB, sum 6975 MB.

## store-1 (server)

The changes were written at 108.4 s; the run ended at 154.9 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 69.0 | 2.0 | 2.6 | 8.7 | 1.8 | 1.0 | 187 | 11391 | 792 | 10 | 0 |
| W1 | 80.1 | 11.7 | 12.2 | 18.0 | 11.4 | 10.6 | 1728 | 11391 | 1815 | 10 | 0 |
| W2 | 108.3 | 40.2 | 40.7 | 46.5 | 39.5 | 38.6 | 6687 | 11391 | 5084 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 55.4 | 267.8 | 6666 | 11345 | 11345 | 11.8 | 5.5 | 0 | 0 | 0 | 0 | 441 | 153959 | 705 | 0 |
| B1 | 10.9 | 36.2 | 2170 | 1642 | 187 | 1.9 | 1.2 | 6 | 2949 | 3 | 0 | 41 | 8234 | 56 | 0 |
| B2 | 27.8 | 124.7 | 4141 | 3300 | 189 | 6.3 | 3.3 | 10 | 6784 | 316 | 69 | 159 | 22785 | 161 | 0 |
| W0 | 1.8 | 2.2 | 792 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 10 | 1099 | 17 |  |
| W1 | 11.4 | 35.9 | 1815 | 1728 | 189 | 1.8 | 1.0 | 6 | 3502 | 28 | 4 | 39 | 9626 | 52 |  |
| W2 | 39.5 | 176.8 | 5084 | 6687 | 189 | 10.8 | 5.6 | 10 | 13514 | 85 | 2 | 334 | 49755 | 226 |  |

The parts of each worktree, before / after its change (s): W0 6.5 / 6.7, W1 6.4 / 6.4, W2 6.4 / 6.4.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 6833 | 6411 | B1 3861, B2 136, R 6824, W0 995, W1 923, W2 970, driver 10 |
| edit | 5518 | 4665 | B1 145, B2 214, R 191, W0 937, W1 1374, W2 4776, driver 10 |

At rest, when all are ready: the sum of Pss 658 MB, alone 32 MB; by label, Pss / alone (MB): B1 87 / 1, B2 115 / 1, R 166 / 22, W0 83 / 0, W1 84 / 0, W2 113 / 0, driver 10 / 8.

At rest, at the end: the sum of Pss 1485 MB, alone 564 MB; by label, Pss / alone (MB): B1 134 / 34, B2 214 / 121, R 167 / 37, W0 125 / 17, W1 148 / 52, W2 686 / 294, driver 10 / 9.

Processor time: setup 467 s, edit 240 s. Peak of the control groups: {'server': 6800} MB, sum 6800 MB.

## store-2 (server)

The changes were written at 13.1 s; the run ended at 59.1 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.6 | 2.0 | 2.5 | 8.4 | 1.8 | 1.1 | 187 | 11391 | 800 | 10 | 0 |
| W1 | 12.7 | 11.5 | 12.0 | 17.7 | 11.3 | 10.5 | 1728 | 11391 | 1894 | 10 | 0 |
| W2 | 13.1 | 39.6 | 40.2 | 46.0 | 39.1 | 38.1 | 6687 | 11391 | 4915 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 430 | 153959 | 679 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 41 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 153 | 22785 | 161 | 1 |
| W0 | 1.8 | 2.2 | 800 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 11.3 | 35.4 | 1894 | 1728 | 189 | 1.4 | 0.7 | 6 | 3502 | 28 | 4 | 41 | 9626 | 50 |  |
| W2 | 39.1 | 175.3 | 4915 | 6687 | 189 | 10.0 | 4.9 | 10 | 13514 | 85 | 2 | 269 | 49756 | 256 |  |

The parts of each worktree, before / after its change (s): W0 6.2 / 6.5, W1 6.3 / 6.2, W2 6.4 / 6.4.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 2944 | 1985 | B1 96, B2 210, R 678, W0 801, W1 1003, W2 926, driver 9 |
| edit | 5344 | 4516 | B1 144, B2 216, R 177, W0 883, W1 1456, W2 4620, driver 10 |

At rest, when all are ready: the sum of Pss 1490 MB, alone 550 MB; by label, Pss / alone (MB): B1 96 / 0, B2 125 / 1, R 131 / 21, W0 100 / 0, W1 470 / 242, W2 559 / 278, driver 9 / 8.

At rest, at the end: the sum of Pss 1590 MB, alone 649 MB; by label, Pss / alone (MB): B1 132 / 32, B2 214 / 121, R 157 / 36, W0 124 / 17, W1 147 / 51, W2 806 / 383, driver 10 / 9.

Processor time: setup 22 s, edit 237 s. Peak of the control groups: {'server': 5199} MB, sum 5199 MB.

## reached-1 (server)

The changes were written at 13.7 s; the run ended at 60.6 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 13.3 |  |  | 2.1 | 1.9 | 1.1 | 187 | 11391 | 805 | 0 | 0 |
| W1 | 13.3 | 11.5 | 13.0 | 17.3 | 11.2 | 10.4 | 1728 | 11391 | 1895 | 6 | 0 |
| W2 | 13.7 | 40.6 | 41.1 | 46.9 | 40.0 | 39.1 | 6687 | 11391 | 5044 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 438 | 153959 | 710 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 39 | 8234 | 56 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 169 | 22785 | 161 | 1 |
| W0 | 1.9 | 2.3 | 805 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 11.2 | 35.2 | 1895 | 1728 | 189 | 1.4 | 0.7 | 6 | 3502 | 28 | 4 | 40 | 9626 | 52 |  |
| W2 | 40.0 | 177.3 | 5044 | 6687 | 189 | 10.4 | 5.3 | 10 | 13514 | 85 | 2 | 281 | 49754 | 236 |  |

The parts of each worktree, before / after its change (s): W0 6.3 / 0.0, W1 6.3 / 5.9, W2 6.3 / 6.4.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 2817 | 1849 | B1 116, B2 172, R 726, W0 921, W1 884, W2 940, driver 9 |
| edit | 5479 | 4620 | B1 147, B2 233, R 192, W0 339, W1 1450, W2 4733, driver 10 |

At rest, when all are ready: the sum of Pss 772 MB, alone 31 MB; by label, Pss / alone (MB): B1 116 / 0, B2 140 / 1, R 166 / 21, W0 114 / 0, W1 114 / 0, W2 113 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1601 MB, alone 651 MB; by label, Pss / alone (MB): B1 135 / 33, B2 215 / 121, R 167 / 37, W0 127 / 17, W1 149 / 52, W2 799 / 382, driver 10 / 9.

Processor time: setup 23 s, edit 233 s. Peak of the control groups: {'server': 5336} MB, sum 5336 MB.

## opt1-1 (server)

The changes were written at 97.3 s; the run ended at 138.4 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 59.7 | 2.0 | 2.5 | 8.4 | 1.8 | 1.0 | 187 | 11391 | 792 | 10 | 0 |
| W1 | 71.0 | 12.1 | 12.5 | 18.3 | 11.8 | 11.0 | 1728 | 11391 | 1970 | 10 | 0 |
| W2 | 95.3 | 34.6 | 35.2 | 41.1 | 34.0 | 33.1 | 6687 | 11391 | 5179 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 46.5 | 193.9 | 6780 | 11345 | 11345 | 12.3 | 6.0 | 0 | 0 | 0 | 0 | 492 | 153959 | 699 | 0 |
| B1 | 11.0 | 31.1 | 2186 | 1642 | 187 | 1.8 | 1.1 | 6 | 2949 | 3 | 0 | 39 | 8234 | 54 | 0 |
| B2 | 24.0 | 91.4 | 4146 | 3300 | 189 | 6.4 | 3.3 | 10 | 6784 | 316 | 69 | 145 | 22785 | 161 | 0 |
| W0 | 1.8 | 2.1 | 792 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 10 | 1099 | 17 |  |
| W1 | 11.8 | 30.9 | 1970 | 1728 | 189 | 1.7 | 1.0 | 6 | 3502 | 28 | 4 | 46 | 9626 | 50 |  |
| W2 | 34.0 | 135.2 | 5179 | 6687 | 189 | 10.6 | 5.7 | 10 | 13514 | 85 | 2 | 331 | 49755 | 230 |  |

The parts of each worktree, before / after its change (s): W0 6.3 / 6.5, W1 6.3 / 6.3, W2 6.4 / 6.5.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 6936 | 6519 | B1 3867, B2 269, R 6927, W0 1192, W1 1054, W2 1154, driver 10 |
| edit | 5609 | 4763 | B1 144, B2 214, R 210, W0 906, W1 1527, W2 4874, driver 10 |

At rest, when all are ready: the sum of Pss 926 MB, alone 89 MB; by label, Pss / alone (MB): B1 128 / 1, B2 171 / 1, R 204 / 78, W0 123 / 1, W1 124 / 0, W2 167 / 0, driver 10 / 8.

At rest, at the end: the sum of Pss 1478 MB, alone 562 MB; by label, Pss / alone (MB): B1 133 / 33, B2 214 / 121, R 164 / 37, W0 124 / 17, W1 147 / 50, W2 686 / 294, driver 10 / 9.

Processor time: setup 351 s, edit 192 s. Peak of the control groups: {'server': 6904} MB, sum 6904 MB.

## cores-1 (server)

The changes were written at 15.1 s; the run ended at 53.9 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.6 | 2.1 | 2.6 | 8.5 | 1.9 | 1.2 | 187 | 11391 | 798 | 10 | 0 |
| W1 | 12.8 | 11.8 | 12.3 | 18.1 | 11.6 | 10.8 | 1728 | 11391 | 1868 | 10 | 0 |
| W2 | 13.1 | 32.6 | 33.1 | 38.9 | 32.1 | 31.1 | 6687 | 11391 | 5432 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 416 | 153959 | 677 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 40 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 153 | 22785 | 161 | 1 |
| W0 | 1.9 | 2.3 | 798 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 10 | 1099 | 17 |  |
| W1 | 11.6 | 37.3 | 1868 | 1728 | 189 | 1.5 | 0.7 | 6 | 3502 | 28 | 4 | 46 | 9626 | 50 |  |
| W2 | 32.1 | 197.4 | 5432 | 6687 | 189 | 10.7 | 5.4 | 10 | 13514 | 85 | 2 | 270 | 49762 | 256 |  |

The parts of each worktree, before / after its change (s): W0 6.2 / 6.5, W1 6.3 / 6.3, W2 6.3 / 6.3.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3303 | 2345 | B1 127, B2 211, R 681, W0 1122, W1 1006, W2 961, driver 9 |
| edit | 5846 | 5022 | B1 143, B2 231, R 177, W0 957, W1 1433, W2 5124, driver 10 |

At rest, when all are ready: the sum of Pss 903 MB, alone 68 MB; by label, Pss / alone (MB): B1 127 / 1, B2 171 / 1, R 183 / 57, W0 123 / 0, W1 123 / 0, W2 167 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1589 MB, alone 650 MB; by label, Pss / alone (MB): B1 132 / 32, B2 213 / 121, R 157 / 36, W0 124 / 17, W1 147 / 51, W2 807 / 384, driver 10 / 9.

Processor time: setup 22 s, edit 260 s. Peak of the control groups: {'server': 5718} MB, sum 5718 MB.

## gcoff-1 (server)

The changes were written at 15.1 s; the run ended at 32.3 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.7 | 2.2 | 2.6 | 8.7 | 2.0 | 1.2 | 187 | 11391 | 801 | 10 | 0 |
| W1 | 12.8 | 11.0 | 11.5 | 17.2 | 10.8 | 10.0 | 1728 | 11391 | 3391 | 10 | 0 |
| W2 | 13.1 |  |  |  |  |  |  |  |  | 0 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 437 | 153959 | 679 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 41 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 158 | 22785 | 161 | 1 |
| W0 | 2.0 | 2.3 | 801 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 10.8 | 37.9 | 3391 | 1728 | 189 | 1.1 | 0.3 | 6 | 3502 | 28 | 4 | 40 | 9626 | 50 |  |

The parts of each worktree, before / after its change (s): W0 6.3 / 6.5, W1 6.3 / 6.2, W2 6.3 / .

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 2888 | 1937 | B1 127, B2 171, R 664, W0 913, W1 883, W2 878, driver 9 |
| edit | 13995 | 13065 | B1 126, B2 158, R 159, W0 969, W1 2908, W2 10272, driver 10 |

At rest, when all are ready: the sum of Pss 906 MB, alone 67 MB; by label, Pss / alone (MB): B1 127 / 1, B2 171 / 1, R 183 / 57, W0 123 / 0, W1 124 / 0, W2 167 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1288 MB, alone 419 MB; by label, Pss / alone (MB): B1 126 / 32, B2 158 / 1, R 157 / 36, W0 120 / 17, W1 561 / 323, W2 156 / 1, driver 10 / 9.

Processor time: setup 22 s, edit 85 s. Peak of the control groups: {'server': 14336} MB, sum 14336 MB.

## parts10-1 (server)

The changes were written at 14.6 s; the run ended at 60.6 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.1 | 2.2 | 2.5 | 7.9 | 1.9 | 1.1 | 187 | 11391 | 801 | 10 | 0 |
| W1 | 12.3 | 11.4 | 11.6 | 16.9 | 11.0 | 10.2 | 1728 | 11391 | 1864 | 10 | 0 |
| W2 | 12.6 | 40.5 | 40.7 | 46.0 | 39.8 | 38.9 | 6687 | 11391 | 5101 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 446 | 153959 | 678 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 45 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 170 | 22785 | 161 | 1 |
| W0 | 1.9 | 2.3 | 801 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 10 | 1099 | 17 |  |
| W1 | 11.0 | 34.5 | 1864 | 1728 | 189 | 1.6 | 0.8 | 6 | 3502 | 28 | 4 | 48 | 9626 | 51 |  |
| W2 | 39.8 | 175.8 | 5101 | 6687 | 189 | 10.4 | 5.2 | 10 | 13514 | 85 | 2 | 273 | 49755 | 256 |  |

The parts of each worktree, before / after its change (s): W0 5.7 / 5.8, W1 5.7 / 5.7, W2 5.7 / 5.7.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3096 | 2130 | B1 127, B2 171, R 661, W0 1021, W1 926, W2 936, driver 9 |
| edit | 5530 | 4704 | B1 142, B2 214, R 174, W0 981, W1 1419, W2 4807, driver 10 |

At rest, when all are ready: the sum of Pss 904 MB, alone 67 MB; by label, Pss / alone (MB): B1 127 / 1, B2 171 / 1, R 183 / 56, W0 123 / 0, W1 124 / 0, W2 167 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1583 MB, alone 643 MB; by label, Pss / alone (MB): B1 132 / 33, B2 214 / 121, R 156 / 36, W0 124 / 17, W1 147 / 51, W2 800 / 377, driver 10 / 9.

Processor time: setup 23 s, edit 237 s. Peak of the control groups: {'server': 5478} MB, sum 5478 MB.

## all-1 (server)

The changes were written at 86.5 s; the run ended at 121.6 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 51.3 |  |  | 2.0 | 1.8 | 1.1 | 187 | 11391 | 795 | 0 | 0 |
| W1 | 62.6 | 12.4 | 13.3 | 18.0 | 12.1 | 11.3 | 1728 | 11391 | 1876 | 6 | 0 |
| W2 | 84.5 | 29.4 | 29.7 | 35.1 | 28.8 | 27.8 | 6687 | 11391 | 5222 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 38.9 | 215.9 | 7005 | 11345 | 11345 | 11.8 | 5.5 | 0 | 0 | 0 | 0 | 492 | 153961 | 676 | 0 |
| B1 | 11.2 | 34.0 | 2338 | 1642 | 187 | 1.9 | 1.1 | 6 | 2949 | 3 | 0 | 41 | 8234 | 55 | 0 |
| B2 | 21.5 | 101.8 | 4500 | 3300 | 189 | 6.3 | 3.2 | 10 | 6784 | 316 | 69 | 153 | 22785 | 161 | 0 |
| W0 | 1.8 | 2.1 | 795 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 12.1 | 33.0 | 1876 | 1728 | 189 | 1.7 | 0.9 | 6 | 3502 | 28 | 4 | 41 | 9626 | 51 |  |
| W2 | 28.8 | 150.5 | 5222 | 6687 | 189 | 10.4 | 5.3 | 10 | 13514 | 85 | 2 | 272 | 49755 | 256 |  |

The parts of each worktree, before / after its change (s): W0 5.8 / 0.0, W1 5.7 / 5.7, W2 5.8 / 5.8.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 7165 | 6771 | B1 4233, B2 171, R 7156, W0 1106, W1 920, W2 1047, driver 9 |
| edit | 5633 | 4808 | B1 144, B2 213, R 190, W0 308, W1 1439, W2 4910, driver 10 |

At rest, when all are ready: the sum of Pss 904 MB, alone 68 MB; by label, Pss / alone (MB): B1 127 / 1, B2 171 / 1, R 183 / 57, W0 123 / 1, W1 124 / 0, W2 167 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1510 MB, alone 575 MB; by label, Pss / alone (MB): B1 132 / 33, B2 213 / 121, R 155 / 35, W0 123 / 17, W1 146 / 51, W2 730 / 309, driver 10 / 9.

Processor time: setup 384 s, edit 203 s. Peak of the control groups: {'server': 7135} MB, sum 7135 MB.

## all-2 (server)

The changes were written at 14.5 s; the run ended at 49.5 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.0 |  |  | 2.0 | 1.8 | 1.0 | 187 | 11391 | 806 | 0 | 0 |
| W1 | 12.2 | 12.2 | 13.0 | 17.7 | 11.9 | 11.1 | 1728 | 11391 | 1981 | 6 | 0 |
| W2 | 12.5 | 29.4 | 29.7 | 35.0 | 28.7 | 27.8 | 6687 | 11391 | 5312 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 411 | 153961 | 679 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 40 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 184 | 22785 | 162 | 1 |
| W0 | 1.8 | 2.1 | 806 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 11.9 | 32.2 | 1981 | 1728 | 189 | 1.5 | 0.8 | 6 | 3502 | 28 | 4 | 38 | 9626 | 50 |  |
| W2 | 28.7 | 151.4 | 5312 | 6687 | 189 | 10.4 | 5.2 | 10 | 13514 | 85 | 2 | 285 | 49754 | 256 |  |

The parts of each worktree, before / after its change (s): W0 5.6 / 0.0, W1 5.7 / 5.6, W2 5.7 / 5.7.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3273 | 2282 | B1 128, B2 182, R 665, W0 1113, W1 959, W2 987, driver 9 |
| edit | 5730 | 4902 | B1 144, B2 226, R 177, W0 337, W1 1549, W2 5005, driver 10 |

At rest, when all are ready: the sum of Pss 907 MB, alone 67 MB; by label, Pss / alone (MB): B1 128 / 1, B2 171 / 1, R 183 / 57, W0 124 / 0, W1 124 / 0, W2 168 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1594 MB, alone 652 MB; by label, Pss / alone (MB): B1 132 / 32, B2 214 / 122, R 157 / 36, W0 125 / 17, W1 147 / 50, W2 809 / 386, driver 10 / 9.

Processor time: setup 23 s, edit 202 s. Peak of the control groups: {'server': 5602} MB, sum 5602 MB.

## timings-1 (server)

The changes were written at 15.2 s; the run ended at 49.8 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 12.7 |  |  | 2.1 | 1.9 | 1.1 | 187 | 11391 | 801 | 0 | 0 |
| W1 | 12.9 | 12.0 | 12.8 | 17.5 | 11.7 | 10.9 | 1728 | 11391 | 1972 | 6 | 0 |
| W2 | 13.2 | 29.1 | 29.3 | 34.6 | 28.4 | 27.5 | 6687 | 11391 | 5422 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R |  |  |  |  |  |  |  |  |  |  |  | 412 | 153961 | 702 | 1 |
| B1 |  |  |  |  |  |  |  |  |  |  |  | 39 | 8234 | 55 | 1 |
| B2 |  |  |  |  |  |  |  |  |  |  |  | 189 | 22785 | 162 | 1 |
| W0 | 1.9 | 2.1 | 801 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 21 | 1099 | 17 |  |
| W1 | 11.7 | 32.2 | 1972 | 1728 | 189 | 1.5 | 0.8 | 6 | 3502 | 28 | 4 | 39 | 9626 | 50 |  |
| W2 | 28.4 | 148.2 | 5422 | 6687 | 189 | 10.3 | 5.2 | 10 | 13514 | 85 | 2 | 272 | 49754 | 236 |  |

The parts of each worktree, before / after its change (s): W0 5.7 / 0.0, W1 5.7 / 5.6, W2 5.7 / 5.7.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3047 | 2070 | B1 128, B2 172, R 684, W0 1023, W1 898, W2 928, driver 9 |
| edit | 5846 | 4996 | B1 144, B2 233, R 190, W0 306, W1 1536, W2 5109, driver 10 |

At rest, when all are ready: the sum of Pss 929 MB, alone 88 MB; by label, Pss / alone (MB): B1 128 / 1, B2 172 / 1, R 205 / 78, W0 124 / 0, W1 124 / 0, W2 168 / 0, driver 9 / 8.

At rest, at the end: the sum of Pss 1596 MB, alone 654 MB; by label, Pss / alone (MB): B1 133 / 33, B2 214 / 122, R 165 / 37, W0 125 / 17, W1 147 / 50, W2 802 / 387, driver 10 / 9.

Processor time: setup 23 s, edit 199 s. Peak of the control groups: {'server': 5715} MB, sum 5715 MB.

## All runs

| run | way | last ready (s) | edit to last result W0 / W1 / W2 (s) | peak Pss setup / edit (MB) | Pss at rest, all ready (MB) | processor time setup / edit (s) |
| --- | --- | --- | --- | --- | --- | --- |
| base-1 | server | 108.7 | 8.7 / 17.9 / 47.6 | 7007 / 5550 | 1166 | 464 / 242 |
| store-1 | server | 108.3 | 8.7 / 18.0 / 46.5 | 6833 / 5518 | 658 | 467 / 240 |
| store-2 | server | 13.1 | 8.4 / 17.7 / 46.0 | 2944 / 5344 | 1490 | 22 / 237 |
| reached-1 | server | 13.7 | 2.1 / 17.3 / 46.9 | 2817 / 5479 | 772 | 23 / 233 |
| opt1-1 | server | 95.3 | 8.4 / 18.3 / 41.1 | 6936 / 5609 | 926 | 351 / 192 |
| cores-1 | server | 13.1 | 8.5 / 18.1 / 38.9 | 3303 / 5846 | 903 | 22 / 260 |
| gcoff-1 | server | 13.1 | 8.7 / 17.2 /  | 2888 / 13995 | 906 | 22 / 85 |
| parts10-1 | server | 12.6 | 7.9 / 16.9 / 46.0 | 3096 / 5530 | 904 | 23 / 237 |
| all-1 | server | 84.5 | 2.0 / 18.0 / 35.1 | 7165 / 5633 | 904 | 384 / 203 |
| all-2 | server | 12.5 | 2.0 / 17.7 / 35.0 | 3273 / 5730 | 907 | 23 / 202 |
| timings-1 | server | 13.2 | 2.1 / 17.5 / 34.6 | 3047 / 5846 | 929 | 23 / 199 |

