# The flow of information from a change of the source to a test result

> **Kind:** design · **For:** developer · **Status:** current; a map in discussion, nothing is built from it · **Stands on:** [requirements.md](../requirement/requirements.md)

This document is a map of what is computed from what, between a change of the
source and the result of a test. It names each thing, the function that
computes it, what its users read from it, and what two versions of a program
can share. It gives the limit: the smallest work that a change needs, when
each other cost is removed.

**The document names no process, no file on a disk, no memory, no fork and no
image of Julia.** The owner asked for this level on 2026-12-11: "let's forget
about processes, Julia images, forks, etc. just follow the information from a
computational, dependency point of view", and "not how it works today, but
what is the limit how it could work, what is the inherent complexity of the
problem". A later document maps the operations of this one to processes,
storage, images, the life of each of them, the parts that exist and the parts
that are missing. [shared-compile.md](shared-compile.md) analyses one such
mapping for the steps D to F of section 2.

The purpose is that of the owner for the whole work (2026-12-10): "more
efficient use of resources and shortening the development cycle". The map
serves no rule of operation for its own sake.

A number "R…" is a requirement of [requirements.md](../requirement/requirements.md).

## 1. The premises

The map holds for a project that keeps these three premises. Each is a
statement of the owner of 2026-12-11.

| | Premise | The words of the owner | What it gives the map |
|---|---|---|---|
| P1 | A top-level form of the project is a definition. No top-level form runs arbitrary code. | "the top level forms are only definitions, so no arbitrary top-level code evaluation is used" | The declarations (C) follow from the definitions (B) by fixed rules. A form reads the program only through the names that it holds and the macros that it expands. |
| P2 | Most changes are changes of a function. | "most changes should be function changes. If not then we should further work on it." | The common case is one of the rows 2 to 5 of section 5, where the change stops early. A count of real changes checks the premise (section 9). |
| P3 | The use list of the last run of a test part, and the changes from that version to the version of now, tell which parts must run. | "it can be inferred from the last map of what a test used. The changes since the last map to the current state tells what needs to run." | No part runs to find out if it must run (section 6). |

The work on the sources that makes P1 true is a work of the projects, not of
this package. A package outside the project does not keep P1. Its version is
one input of the program, and it does not change during the cycle of a change.

## 2. The things

![The things and the functions between them](diagrams/information-flow-things.svg)

| | Thing | One unit | Computed from | What its users read |
|---|---|---|---|---|
| A | source text | one file | the person or the AI; or a print of B | |
| B | definition | one top-level form: a method, a struct, a constant, a macro, an import or export line, a test part | a parse of A; or the person or the AI directly | its content. The line of the form in its file is no part of the content. |
| C | declarations | the methods of one function; the layout of one type; the value of one constant; one macro; the names of one module | the definitions that declare it (P1) | the answer to one question: "which methods match this call", "what is the layout of this type", "what is the value", "what does this name mean in this module" |
| D | lowered code | one method | its definition, the macros that it expands, and the meaning of its names | |
| E | inferred code | one instance: a method and argument types. Functions that call each other in a circle are one unit. | D, the answers of C, and the summary of each instance that it calls | its summary: the return type and the effects |
| F | optimized code | one instance | E, the layouts, the constants, and the body of each callee that it inlines | its call interface, which follows from the summary. It names each other thing by a name, not by a place. |
| G | program that can run | a set of F | the F of the instances that a run needs, with each name bound to a place | |
| H | test part | one part | its definition and its data files | |
| I | result | one part on one program | a run of H on G | |
| J | use list | one part on one program | the same run: each thing that the run read | |

The words of the owner for these things: the source text tree (A), the bound
program source object (B), the lowered code (D), the type inferred data (E),
the LLVM optimized code (F), the test functions (H), the map of what a test
uses (J), and the test results (I).

**A and B are two forms of one source.** A parse gives B from A, and a print
gives A from B. The person or the AI can change either one. When the change is
in B, no parse runs, and A is printed only when a reader needs the file.

**The line of a form is not its content.** A new comment above a form, or a
form that moves in its file, gives each form below it another line. The
content of those forms is equal, so no value that is computed from them
changes. The line is a small fact beside the definition, for a stack trace and
for a debugger.

## 3. A version, and what two versions share

A version of the program is a table from each slot to the content of its
definition. A slot is the place of one definition: a method of a function with
its signature, a type, a constant, a line of names of a module, a test part.

- The source has many versions: each commit, each branch, each worktree, each
  state between two changes of an agent.
- The difference of two versions is the set of the slots whose content
  differs. With a key from the content for each definition, and for each group
  of definitions, the cost to find the difference follows the size of the
  difference, not the size of the program.
- Two versions share each definition with equal content. They also share each
  value of C to J whose inputs are equal in both.

## 4. The three rules of the limit

1. **Equal inputs give one value, and it is computed one time (R9).** The key
   of a value is the content of the inputs that it used. Two changes one after
   the other, two branches, two agents, each test part, the land and CI all
   share the value (R7, R8, R24).
2. **A change stops where a value comes out equal (R6).** A value that is
   computed again and that equals the value of before changes nothing for its
   users.
3. **Nothing is computed before a user needs it.** The demand is "the result
   of part P on version V". E and F are computed only for the instances that a
   demanded part runs. A list of recorded calls is a guess of the demand: it
   lets the work start before the demand comes, and it changes no result.

The stop of rule 2 depends on what a user reads. A caller reads three things
of a callee:

![What the code of a caller reads of a callee](diagrams/information-flow-callee.svg)

1. Which methods match the call. The answer changes only when a method whose
   signature meets the argument types of the call comes, leaves or changes its
   signature.
2. The summary of the callee. A new body with the same return type and the
   same effects gives an equal summary.
3. The body of the callee, only when the caller inlines it or computes it at
   compile time.

So a new body reaches the callers that inline it, and no other caller. A
caller that inlines it gets new optimized code and keeps its own summary, so
the change stops one level above that caller.

## 5. What one change makes new

| | The change | Declarations (C) | Code that is computed again (D, E, F) | Parts that run again |
|---|---|---|---|---|
| 1 | a comment, or forms that move in a file | none | none: the content of each form is equal | none |
| 2 | the body of a method; the return type stays | none: the signature is equal | D, E and F of the method | the parts that ran it |
| 3 | the body of a small function that callers inline | none | the same, and F of each chain of callers, to the first caller that does not inline | the parts that ran it |
| 4 | a body, and the return type changes | none | the same, and E of the callers, level by level, until a summary comes out equal | the parts that ran it |
| 5 | a new method of a function that exists | the methods of that function | the calls whose argument types meet the new signature, where the answer "which methods match" differs | the parts that made such a call |
| 6 | a field of a struct | the type; each method that names it; each constant that holds a value of it | each instance that uses the type | the parts that used the type |
| 7 | the value of a constant | the constant | the instances that read it | the parts that read it |
| 8 | a macro | the macro | D of each method whose expansion differs, and then as row 2, 3 or 4 | the parts that ran those methods |
| 9 | an export or import line | the names of the module | the methods in which a name now means another thing | the parts that ran those methods |
| 10 | a test part only | none | the code of the part | that part |
| 11 | a data file of a test | none | none | the parts that read the file |

P2 says that the rows 2 to 5 are the common ones.

## 6. The tests

A run of a part is a function of what it read. The use list J holds each thing
that the run read:

- each instance whose code ran;
- each question that the run asked of the declarations: which methods match a
  call, what a name means, the value of a constant;
- the definition of the part, and each data file that it opened.

**The rule (P3).** Take the use list of the last run of a part, on version V0.
Take the difference of V0 and the version of now, V1 (section 3).

```
result of P on V1  =  the stored result of P on V0,  when no thing of J(P, V0) is in the difference
                   =  a new run of P on V1,          in each other case
```

The rule needs no run to answer. It is correct because a run that reads equal
things takes the same way: the run can meet a new thing only through a thing
that it read, and that thing would be in the difference. The questions are in
the list for that reason: a new method changes no instance that ran, and it
changes the answer of a question that the run asked.

The reverse of the use lists is a table from each thing to the parts that read
it. With it, the cost to find the parts follows the size of the difference.

Two limits stay:

- **A new part has no use list.** It runs one time.
- **A part must be a function of what the list holds.** A part that reads the
  clock, a random number, the order of tasks or a file outside the tree gives
  a result that the list does not explain. Such a part declares what it reads,
  or it runs each time.

## 7. Examples of use

### 7.1 The AI changes the body of a function and asks for the test results

![The flow of one change of a body](diagrams/information-flow-change.svg)

1. The difference of the two versions is one definition, `f`.
2. The signature of `f` is equal, so no declaration changes.
3. The reverse of the use lists gives the parts that read `f`: for example 12
   of 1,500. The results of the other 1,488 parts are valid with no run.
4. The 12 parts need a program with the new `f`. D, E and F of `f` are
   computed. The summary is equal, so each caller that does not inline `f`
   keeps its code.
5. That compile is done one time. Each of the 12 parts uses it, and so does
   each other version that holds the same `f`.
6. The 12 parts run. Each gives a new result and a new use list.

The work is the parse of one form, the compile of a few instances, and the run
of 12 parts.

### 7.2 The AI adds a method to a function that exists

1. The difference is one new slot. The methods of the function change.
2. Each call of the function asked "which methods match these argument types".
   For argument types that do not meet the new signature, the answer is equal,
   and the change stops there.
3. For the other calls, the code of the caller is computed again. Where its
   summary is equal, the change stops one level above.
4. The parts whose use list holds a question that the new method answers in
   another way run again. This includes a call that was decided at run time.

### 7.3 Two agents work on two branches, and both land

1. Agent 1 changes `f`. Agent 2 changes `g`. Each version is the base and one
   new definition.
2. Each value outside the reach of the two changes exists one time, for the
   base and for both versions.
3. A part that read neither `f` nor `g` has one result, valid on the three
   versions.
4. The merged version is the base and both changes. A part that read `f` and
   not `g` has, on the merged version, the inputs that it had on the branch of
   agent 1. Its result exists.
5. Only the parts that read both `f` and `g` have new inputs. The land runs
   only those.

### 7.4 The AI changes the definition, not the text

1. The change is in B. No parse runs.
2. Each step from the difference on is that of 7.1.
3. The text of the file is a print of its definitions. It is made when a
   reader needs the file: a person, a tool that reads text, or a commit.

### 7.5 A new worktree, a new agent, or a new machine

1. The version is known: a table of slots.
2. Each value that the demand needs has a key from its inputs. A value with
   that key that another version, agent or machine computed is the value.
3. The work is the difference between this version and the versions whose
   values exist, and no more.

## 8. The cost that stays

P1 and P3 take two things out of the problem: code that makes definitions, and
a test whose uses are not known before it runs. These stay, in each design:

- **A new method can change each call whose types meet it.** The question
  "which methods match" is over the whole program. The types bound the reach
  of the change, not the files and not the packages.
- **Inferred code depends on its callees, level by level.** With no stop at
  the summary, a change of a low function reaches almost each function above
  it. In the program of projectured, "who can call it" reaches 2,517 of 2,565
  top-level forms from one function of the kernel (`architecture.md`, the
  measure of 2026-11-24). With the stop, a change of a body ends after the
  callers that inline it.
- **A struct is an identity.** A changed field gives a new type. Each method
  and each value that names the type follows.
- **Optimized code names other things.** F can be shared only when each of its
  references is a name. The bind of the names to places is a step for each
  program that runs. It is small beside the compile.
- **The run of a part takes its time.** No result inside one run is shared.
  Only smaller parts make this cost less.
- **The two limits of section 6:** the first run of a new part, and a part
  that is not a function of its use list.

The smallest cost of a change, for a demand of test results, is the sum of
four items:

1. Read the change: the difference of two versions.
2. Compute again each declaration and each lowered code whose inputs are in
   the difference.
3. Infer and optimize each instance that is in the reach of the change and
   that a demanded part runs.
4. Run each part whose use list meets the difference.

Each other cost is overhead that a design can remove: a load of code that did
not change, a start, the second compile of one instance in another place, the
bind of names that did not move, and the run of a part whose inputs are equal.

## 9. The statements and their measures

Each statement of the map needs a measure before a design stands on it (R35).
No statement has a measure of its own yet.

| | Statement | Serves | The measure | Result |
|---|---|---|---|---|
| M1 | A value has a key from the content of its inputs, and it is computed one time. | R9, R7, R8, R24 | the computations of one cycle that have a key that was computed before | not measured |
| M2 | A change stops where a value comes out equal: at the declarations, at the summary, at the answer of a match question. | R6 | the instances that a change infers and optimizes, against the count with no stop | not measured. With no stop: 2,517 of 2,565 forms from one kernel function. |
| M3 | Code is computed for the demand only. | R6, R3 | the instances that a cycle compiles and that no demanded part runs | not measured |
| M4 | A part runs again only when its last use list meets the difference (P3). | R6, R9 | the parts that run, against the parts whose result differs from the stored one; and each part that the rule left out and whose result differs | not measured |
| P1 | A top-level form is a definition. | M1 to M4 | the top-level forms of a project that are no definition | the work on the sources is in progress |
| P2 | Most changes are changes of a function. | M2 | the share of the real changes of a project that are one of the rows 2 to 5 | before the work on the sources (a count of 2026-11-30, projectured-julia): 85 of 122 code commits changed a thing outside a function. To count again after that work. If most changes are still outside a function, the sources need more work. |
