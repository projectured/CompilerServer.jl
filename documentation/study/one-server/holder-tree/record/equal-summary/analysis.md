## named-1 (server)

The changes were written at 104.5 s; the run ended at 149.4 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 67.1 | 2.1 | 2.7 | 8.6 | 1.9 | 1.1 | 187 | 11391 | 786 | 10 | 0 |
| W1 | 77.8 | 11.6 | 12.1 | 17.9 | 11.3 | 10.5 | 1728 | 11391 | 1758 | 10 | 0 |
| W2 | 104.5 | 38.6 | 39.1 | 45.0 | 38.0 | 37.1 | 6687 | 11391 | 4756 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | that name one in their edges | of them, an instance of one | of them, with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 53.2 | 263.1 | 6682 | 11345 | 11345 | 12.0 | 5.8 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 429 | 153962 | 707 | 0 |
| B1 | 10.6 | 35.5 | 2197 | 1642 | 187 | 1.8 | 1.1 | 6 | 2949 | 3 | 0 | 11 | 11 | 0 | 38 | 8234 | 56 | 0 |
| B2 | 26.3 | 120.0 | 4237 | 3300 | 189 | 6.2 | 3.2 | 10 | 6784 | 316 | 69 | 610 | 610 | 16 | 140 | 22786 | 161 | 0 |
| W0 | 1.9 | 2.2 | 786 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 11 | 1099 | 17 |  |
| W1 | 11.3 | 34.6 | 1758 | 1728 | 189 | 1.8 | 1.0 | 6 | 3502 | 28 | 4 | 51 | 51 | 4 | 52 | 9626 | 52 |  |
| W2 | 38.0 | 172.1 | 4756 | 6687 | 189 | 10.4 | 5.5 | 10 | 13514 | 85 | 2 | 1187 | 1187 | 2 | 312 | 49754 | 220 |  |

The parts of each worktree, before / after its change (s): W0 6.4 / 6.6, W1 6.3 / 6.4, W2 6.3 / 6.4.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 6866 | 6445 | B1 3959, B2 137, R 6856, W0 912, W1 961, W2 834, driver 10 |
| edit | 5189 | 4333 | B1 146, B2 215, R 209, W0 726, W1 1309, W2 4444, driver 11 |

At rest, when all are ready: the sum of Pss 1186 MB, alone 281 MB; by label, Pss / alone (MB): B1 117 / 1, B2 137 / 1, R 164 / 21, W0 115 / 1, W1 114 / 0, W2 529 / 249, driver 10 / 8.

At rest, at the end: the sum of Pss 438 MB, alone 95 MB; by label, Pss / alone (MB): B1 136 / 34, R 165 / 35, W0 127 / 17, driver 10 / 9.

Processor time: setup 455 s, edit 234 s. Peak of the control groups: {'server': 7306} MB, sum 7306 MB.

## cone-1 (server)

The changes were written at 106.5 s; the run ended at 153.3 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | of it, the exit and the rest (s) | instances compiled or marked | calls of the records | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 67.9 | 2.4 | 2.9 | 8.9 | 2.2 | 1.4 | 187 | 11391 | 792 | 10 | 0 |
| W1 | 78.9 | 11.7 | 12.2 | 18.1 | 11.4 | 10.6 | 1728 | 11391 | 1793 | 10 | 0 |
| W2 | 106.5 | 40.5 | 41.0 | 46.8 | 39.9 | 38.9 | 6687 | 11391 | 5158 | 10 | 0 |

| holder | compiler child (s) | its processor time (s) | its peak (MB) | marked | of them, with no code before the change | inference (s) | of it, the collector (s) | reached parts | ended instances | of a changed method | with inlined code of one | that name one in their edges | of them, an instance of one | of them, with inlined code of one | load (ms) | code instances of the file | alone after the load (MB) | from the store |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 54.5 | 266.5 | 6492 | 11345 | 11345 | 11.4 | 5.3 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 433 | 153962 | 705 | 0 |
| B1 | 10.7 | 35.0 | 2183 | 1642 | 187 | 1.7 | 1.0 | 6 | 2949 | 3 | 0 | 11 | 11 | 0 | 39 | 8234 | 56 | 0 |
| B2 | 27.2 | 121.2 | 4147 | 3300 | 189 | 6.2 | 3.2 | 10 | 6784 | 316 | 69 | 610 | 610 | 16 | 148 | 22786 | 161 | 0 |
| W0 | 2.2 | 2.6 | 792 | 187 | 187 | 0.0 | 0.0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 10 | 1099 | 17 |  |
| W1 | 11.4 | 35.1 | 1793 | 1728 | 189 | 1.7 | 0.9 | 6 | 3502 | 28 | 4 | 51 | 51 | 4 | 46 | 9626 | 52 |  |
| W2 | 39.9 | 173.6 | 5158 | 6687 | 189 | 10.6 | 5.6 | 10 | 13514 | 85 | 2 | 1187 | 1187 | 2 | 329 | 49754 | 226 |  |

| holder | method instances of the cone | of changed methods | that name a changed method | that name code that the compiler can run | one of the two | with the copies of the debug information | with a method as each instance | with the copies by stored source | ended instances that need new code | by stored source |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| R | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| B1 | 7010 | 6 | 28 | 4 | 30 | 38 | 38 | 38 | 18 | 18 |
| B2 | 20755 | 517 | 2823 | 0 | 2823 | 2876 | 2876 | 2876 | 663 | 663 |
| W0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| W1 | 8379 | 66 | 87 | 36 | 87 | 87 | 87 | 87 | 51 | 51 |
| W2 | 49194 | 482 | 5624 | 3280 | 7781 | 8913 | 8913 | 9205 | 1828 | 1804 |

The parts of each worktree, before / after its change (s): W0 6.2 / 6.6, W1 6.3 / 6.5, W2 6.4 / 6.4.

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 6673 | 6250 | B1 3868, B2 137, R 6663, W0 978, W1 968, W2 1102, driver 10 |
| edit | 5594 | 4739 | B1 147, B2 226, R 190, W0 795, W1 1352, W2 4850, driver 11 |

At rest, when all are ready: the sum of Pss 1184 MB, alone 281 MB; by label, Pss / alone (MB): B1 116 / 1, B2 137 / 1, R 164 / 21, W0 114 / 1, W1 113 / 0, W2 530 / 249, driver 10 / 8.

At rest, at the end: the sum of Pss 1486 MB, alone 563 MB; by label, Pss / alone (MB): B1 135 / 34, B2 215 / 122, R 166 / 37, W0 126 / 17, W1 149 / 52, W2 685 / 293, driver 11 / 9.

Processor time: setup 459 s, edit 236 s. Peak of the control groups: {'server': 6642} MB, sum 6642 MB.

## All runs

| run | way | last ready (s) | edit to last result W0 / W1 / W2 (s) | peak Pss setup / edit (MB) | Pss at rest, all ready (MB) | processor time setup / edit (s) |
| --- | --- | --- | --- | --- | --- | --- |
| named-1 | server | 104.5 | 8.6 / 17.9 / 45.0 | 6866 / 5189 | 1186 | 455 / 234 |
| cone-1 | server | 106.5 | 8.9 / 18.1 / 46.8 | 6673 / 5594 | 1184 | 459 / 236 |

