## stock-1 (stock)

The changes were written at 41.5 s; the run ended at 57.9 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | stale instances | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 35.5 | 3.9 | 4.0 | 14.9 |  |  |  | 10 | 0 |
| W1 | 41.5 | 7.3 | 9.6 | 14.4 |  |  |  | 10 | 0 |
| W2 | 40.4 | 5.4 | 6.7 | 16.5 |  |  |  | 10 | 0 |

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3957 | 3782 | W0 989, W1 1529, W2 1453 |
| edit | 4870 | 4687 | W0 1575, W1 1628, W2 1686 |

At rest, when all are ready: the sum of Pss 3909 MB, alone 3734 MB; by label, Pss / alone (MB): W0 988 / 953, W1 1491 / 1422, W2 1429 / 1359.

At rest, at the end: the sum of Pss 4536 MB, alone 4352 MB; by label, Pss / alone (MB): W0 1348 / 1299, W1 1628 / 1561, W2 1560 / 1492.

Processor time: setup 130 s, edit 58 s. Peak of the control groups: {'W0': 1597, 'W1': 1632, 'W2': 1697} MB, sum 4926 MB.

## server-1 (server)

The changes were written at 154.4 s; the run ended at 291.7 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | stale instances | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 2.6 | 1.3 | 1.6 | 2.0 | 1.2 | 4 | 466 | 10 | 0 |
| W1 | 52.4 | 60.8 | 61.0 | 61.5 | 60.6 | 529 | 2274 | 10 | 0 |
| W2 | 154.4 | 136.5 | 136.8 | 137.2 | 136.3 | 2618 | 4403 | 10 | 0 |

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3826 | 3333 | B1 3497, B2 118, R 1948, W0 314, W1 289, W2 321, driver 9 |
| edit | 4648 | 4130 | B1 96, B2 102, R 134, W0 187, W1 1996, W2 4185, driver 10 |

At rest, when all are ready: the sum of Pss 707 MB, alone 173 MB; by label, Pss / alone (MB): B1 78 / 1, B2 61 / 1, R 112 / 26, W0 63 / 1, W1 61 / 1, W2 321 / 135, driver 9 / 8.

At rest, at the end: the sum of Pss 764 MB, alone 244 MB; by label, Pss / alone (MB): B1 74 / 13, B2 87 / 36, R 104 / 33, W0 73 / 9, W1 77 / 25, W2 340 / 120, driver 10 / 9.

Processor time: setup 296 s, edit 376 s. Peak of the control groups: {'server': 4658} MB, sum 4658 MB.

## stock-2 (stock)

The changes were written at 41.4 s; the run ended at 56.0 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | stale instances | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 32.8 | 3.8 | 3.9 | 14.5 |  |  |  | 10 | 0 |
| W1 | 41.4 | 7.2 | 9.5 | 14.1 |  |  |  | 10 | 0 |
| W2 | 41.4 | 5.1 | 6.1 | 12.3 |  |  |  | 10 | 0 |

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3838 | 3664 | W0 1069, W1 1364, W2 1437 |
| edit | 4946 | 4764 | W0 1688, W1 1624, W2 1645 |

At rest, when all are ready: the sum of Pss 3782 MB, alone 3607 MB; by label, Pss / alone (MB): W0 1052 / 1016, W1 1319 / 1250, W2 1411 / 1341.

At rest, at the end: the sum of Pss 4709 MB, alone 4527 MB; by label, Pss / alone (MB): W0 1441 / 1392, W1 1624 / 1558, W2 1645 / 1577.

Processor time: setup 128 s, edit 53 s. Peak of the control groups: {'W0': 1712, 'W1': 1636, 'W2': 1655} MB, sum 5003 MB.

## server-2 (server)

The changes were written at 152.5 s; the run ended at 290.0 s.

| worktree | ready (s from start) | edit to first result (s) | edit to median result (s) | edit to last result (s) | compile child (s) | stale instances | compile child peak (MB) | parts after | not done |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W0 | 2.2 | 1.3 | 1.6 | 2.1 | 1.2 | 4 | 465 | 10 | 0 |
| W1 | 51.6 | 60.1 | 60.3 | 60.8 | 59.9 | 529 | 2391 | 10 | 0 |
| W2 | 152.5 | 136.7 | 137.0 | 137.4 | 136.4 | 2618 | 3948 | 10 | 0 |

| phase | peak of the sum of Pss (MB) | peak of the sum alone (MB) | peak of Pss by label (MB) |
| --- | --- | --- | --- |
| setup | 3856 | 3368 | B1 3535, B2 116, R 2037, W0 302, W1 238, W2 305, driver 9 |
| edit | 4177 | 3664 | B1 89, B2 93, R 113, W0 213, W1 2126, W2 3717, driver 10 |

At rest, when all are ready: the sum of Pss 683 MB, alone 155 MB; by label, Pss / alone (MB): B1 81 / 1, B2 61 / 1, R 104 / 23, W0 63 / 1, W1 61 / 0, W2 305 / 120, driver 9 / 8.

At rest, at the end: the sum of Pss 583 MB, alone 141 MB; by label, Pss / alone (MB): B1 87 / 13, B2 93 / 35, R 113 / 34, W0 87 / 10, W1 85 / 25, W2 108 / 16, driver 9 / 9.

Processor time: setup 292 s, edit 374 s. Peak of the control groups: {'server': 4197} MB, sum 4197 MB.

## All runs

| run | way | last ready (s) | edit to last result W0 / W1 / W2 (s) | peak Pss setup / edit (MB) | Pss at rest, all ready (MB) | processor time setup / edit (s) |
| --- | --- | --- | --- | --- | --- | --- |
| stock-1 | stock | 41.5 | 14.9 / 14.4 / 16.5 | 3957 / 4870 | 3909 | 130 / 58 |
| server-1 | server | 154.4 | 2.0 / 61.5 / 137.2 | 3826 / 4648 | 707 | 296 / 376 |
| stock-2 | stock | 41.4 | 14.5 / 14.1 / 12.3 | 3838 / 4946 | 3782 | 128 / 53 |
| server-2 | server | 152.5 | 2.1 / 60.8 / 137.4 | 3856 / 4177 | 683 | 292 / 374 |

