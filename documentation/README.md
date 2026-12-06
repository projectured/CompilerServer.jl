# The documentation

> **Kind:** reference · **For:** developer · **Status:** current · **Stands on:** every document in this folder

This folder holds the documents of CompilerServer.jl, from what it must do to
how it is built. This file is the map. It has the structure of the
documentation of projectured-julia, so a reader who knows one knows the other.

## The folders and the chain

Each folder answers one question that a reader brings. Each row stands on the
row above it.

```
requirement/   what must it do, and what weighs more
  └─ design/   how is it built, why not otherwise, and what does each decision measure
```

The folders `rule/`, `guide/` and `package/` of that structure are not here yet,
because nothing is in them.

## Every document

| Document | Kind | What it answers |
| --- | --- | --- |
| [requirements.md](requirement/requirements.md) | what | What must the compiler server do, what weighs more, and how do the requirements oppose each other? `R…` |
| [shared-compile.md](design/shared-compile.md) | decision | How can the processes of a machine share one compile: one store, a process for each source tree, and one code process? An analysis in discussion, nothing decided. |

## The header

Every document starts with one block-quote line under its title:

```markdown
> **Kind:** decision · **For:** developer · **Status:** current · **Stands on:** [requirements.md](../requirement/requirements.md)
```

**Kind** is one of `why`, `what`, `decision`, `rule`, `design`, `reference` and
`procedure`, as in projectured-julia. **Status** is `current`, `snapshot
<date>`, or `superseded by <document>`; a qualifier can follow `current` after
a semicolon. **Stands on** names the documents that the document depends on
directly.

A design document holds a table of its decisions: the requirements that each
serves and costs, the probe that measures it, and its result (R35).

## The neighbours

| Folder | What it holds |
| --- | --- |
| [../docs/](../docs/) | The architecture of today (`architecture.md`), the changes of Julia (`julia-changes.md`), the design of the parts (`compile-apart.md`) and of the linked products (`linked-products.md`), their diagrams, and the scripts of the probes (`probe/`, `probes/`). |
| [../plan/pending/](../plan/pending/) and [../plan/done/](../plan/done/) | The plans. A done plan is a step of the history. |
| [../bench/](../bench/) | The runs that measure a build: times, memory, processor time. |
| [../test/](../test/) | The unit tests and the gates. |
