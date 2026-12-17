# The documentation

> **Kind:** reference · **For:** developer · **Status:** current · **Stands on:** every document in this folder

This folder holds the documents of CompilerServer.jl, from what it must do to
how it is built and what the probes measured. This file is the map. It has the
structure of the documentation of projectured-julia, so a reader who knows one
knows the other.

## The folders and the chain

Each folder answers one question that a reader brings. Each row stands on the
row above it.

```
requirement/   what must it do, and what weighs more
  └─ design/   how is it built, why not otherwise, and what does each decision measure
```

Beside the chain:

```
study/         the probes: experiments and their scripts, which measure a decision before it holds
```

The folders `rule/`, `guide/` and `package/` of that structure are not here yet,
because nothing is in them. The diagrams of the design are in
`design/diagrams/`: each has a source, for Graphviz (`.dot`) or for mscgen
(`.msc`, a sequence of messages), and `design/diagrams/build.sh` makes the
pictures again.

## Every document

In the order of the chain.

| Document | Kind | What it answers |
| --- | --- | --- |
| [requirements.md](requirement/requirements.md) | what | What must the compiler server do, what weighs more, and how do the requirements oppose each other? `R…` |
| [development-cycle.md](design/development-cycle.md) | why | What does the development cycle of coding agents need, which issues do stock Julia and Revise have with it, and which solutions does this project propose? No numbers, and no knowledge of this project needed. |
| [tour.md](design/tour.md) | why | What problem do the modified Julia and the compiler server solve, how do the two projects fit together, and what is a product and what is a study? Start here. |
| [tour-julia.md](design/tour-julia.md) | why | Which fault of stock Julia makes each change of Julia necessary, what does the change do, and what does it give in numbers? |
| [tour-server.md](design/tour-server.md) | why | What is each concept of the compiler server, from the code part and the store to the holders, their children and the shared memory, and what does each save in time and memory? |
| [architecture.md](design/architecture.md) | decision | How does a build work in stock Julia, in the merged branch and in CompilerServer.jl, where does the time go, and which decisions shape the package? |
| [compile-apart.md](design/compile-apart.md) | design | How is the code of each function compiled apart from its load, kept as a part, and installed? |
| [linked-products.md](design/linked-products.md) | design | How is a package file, and later an image, written by a link of stored parts, with no run of the package? |
| [julia-changes.md](design/julia-changes.md) | reference | Which changes of Julia does the package need, and which can go upstream? |
| [shared-compile.md](design/shared-compile.md) | decision | How can the processes of a machine share one compile: one store, a process for each source tree, and one code process? An analysis in discussion, nothing decided. |
| [information-flow.md](design/information-flow.md) | design | What is computed from what, between a change of the source and a test result, what can two versions share, and what is the smallest work that a change needs? A map with no process, storage or image; in discussion. |
| [edit-to-result.md](design/edit-to-result.md) | design | How does the tree of holders bring a saved edit to a test result: which process does each step, where does each result stay and for how long, what do real edits need, what checks the result, and what does it cost? |
| [probe/README.md](study/probe/README.md) | study | Which scripts measured the check of the written pages and the start of a process (sections 11.6 and 11.7 of the architecture)? |
| [probes/changes/README.md](study/probes/changes/README.md) | study | How did the probe of a file of changes beside the image of the first build work? |
| [copy-writes/README.md](study/copy-writes/README.md) | study | What does a copy of a process by `fork` write while it runs a test part, by kind, and which of these writes can be avoided? |
| [one-server/README.md](study/one-server/README.md) | study | Where does the runtime of Julia keep the version of a program, and what must change so that one server holds many versions and makes a run process for each? A study of the source, with a probe that it proposes. |
| [one-server/client-fork/README.md](study/one-server/client-fork/README.md) | study | Can a fork of a holder run as if the process that asked had started it, with its terminal, its folder, its arguments, its environment and its memory limit, and what does that cost? |
| [one-server/fork-threads/README.md](study/one-server/fork-threads/README.md) | study | Can a fork of a process with one thread start threads that run tasks, what must Julia change for that, and what does it cost? |

## The header

Every document starts with one block-quote line under its title:

```markdown
> **Kind:** decision · **For:** developer · **Status:** current · **Stands on:** [requirements.md](../requirement/requirements.md)
```

**Kind** is one of `why`, `what`, `decision`, `rule`, `design`, `reference`,
`procedure` and `study`, as in projectured-julia. **Status** is `current`,
`snapshot <date>`, or `superseded by <document>`; a qualifier can follow
`current` after a semicolon. **Stands on** names the documents that the
document depends on directly.

A design document holds a table of its decisions: the requirements that each
serves and costs, the probe that measures it, and its result (R35).

## The neighbours

| Folder | What it holds |
| --- | --- |
| [../plan/pending/](../plan/pending/) and [../plan/done/](../plan/done/) | The plans. A done plan is a step of the history, so it names the paths of its time. |
| [../bench/](../bench/) | The runs that measure a build: times, memory, processor time. |
| [../test/](../test/) | The unit tests and the gates. |
