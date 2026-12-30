# ADR-0001: Context Map and Repository Placement

**Status:** Accepted
**Decided by:** Engineering Lead, at the owner's request
**Stage:** `v_sketch`

## Context

The engine-agnostic flow engine introduces several bounded contexts: Definitions, Runtime, Jobs, Scheduling, History, Ops Insight, Agent Session and Knowledge. Around it sit existing repositories: the Center of Excellence (CoE) repository, `COPUR/agentops-choreography`, `COPUR/model-routing-governor`, the AOUI repository and the current Python orchestrator. Creating one repository per context up front would multiply maintenance before any context has real build work.

## Decision

**Principle: split by bounded context, but open a new repository only when a context's first real build card arrives (YAGNI).**

1. **This repository (`COPUR/flow-engine-port`) holds the kernel:** the Job/Flow/Step kernel, the ports, the Temporal adapter, the in-memory adapter and the contract TCK. It also holds **`OpsInsightPort` and its engine adapters**, because reading the engine is the engine's job. The **own Java engine adapter** may split into its own repository later.
2. **Ops Insight surfaces** (MCP server, AOUI API, Telegram `/status`) are **thin inbound adapters** that call `OpsInsightPort`. They contain no diagnosis logic of their own.
3. **The CoE's Zeabur-derived Z3 root-cause diagnosis consumes `OpsInsightPort`** rather than reimplementing it.
4. **The Ops Insight Temporal adapter only reads Temporal**, so it can serve the **current Python orchestrator without touching its code**.
5. **Ops Insight is recommended as the first build card, after the stalled backlog.** Stalls have been found by the owner before the system found them; Ops Insight addresses that directly.
6. **Agent Session is the orchestrator's own domain.** It is the core of the future Java/Spring orchestrator rewrite, built on this engine. Its design lives here in the `v_sketch` for now. The current Python orchestrator is not retrofitted.
7. **Event contracts** (AgentEvent and execution events as CloudEvents schemas) are the shared published language and live in **`COPUR/agentops-choreography`**.
8. **Model and effort selection** lives in **`COPUR/model-routing-governor`**. Every model call in a Turn goes through it.
9. **Knowledge Pack:** generic rules live in the **CoE repository** (the standards owner); adapter-specific notes live next to each adapter.
10. **Zeabur and Waltz per-PR lenses** (Z1, Z2, Z7, W1–W4) stay in the **CoE**. W2 lineage may read flow definitions as data.
11. **Orchestrator features O2, O3, O5, O7 and O8 move to Agent Session** in the Java rewrite.
12. **AOUI is UI only** and never calls an engine directly.

## Context Map

```mermaid
flowchart LR
    subgraph FE["COPUR/flow-engine-port (kernel)"]
        K[Job / Flow / Step kernel]
        P[Ports]
        TA[Temporal adapter]
        MA[In-memory adapter]
        JA[Own Java engine adapter - may split later]
        OIP[OpsInsightPort + engine adapters]
        TCK[Contract TCK]
        ASD[Agent Session design - v_sketch only]
    end
    subgraph SURF["Ops Insight surfaces (thin inbound adapters)"]
        MCP[MCP server]
        OAPI[AOUI ops API]
        TGS[Telegram /status]
    end
    subgraph COE["CoE repository"]
        Z3[Z3 root-cause diagnosis]
        LENS[Per-PR lenses Z1 Z2 Z7 W1-W4]
        KG[Generic knowledge rules]
    end
    subgraph CHOR["COPUR/agentops-choreography"]
        EC[Event contracts: AgentEvent and execution events as CloudEvents schemas]
    end
    subgraph GOV["COPUR/model-routing-governor"]
        MR[Model and effort selection]
    end
    subgraph RW["Future Java/Spring orchestrator rewrite"]
        AS[Agent Session - orchestrator domain]
    end
    AOUI[AOUI - UI only]
    PY[Current Python orchestrator]

    MCP --> OIP
    OAPI --> OIP
    TGS --> OIP
    Z3 -->|consumes| OIP
    OIP --> TA
    OIP -. read-only .-> PY
    AOUI -->|REST + SSE only| FE
    K --> P
    P --> TA & MA & JA
    FE -. publishes .-> EC
    AS -->|built on| K
    AS -->|every model call in a Turn| MR
    AS -. conforms to .-> EC
    ASD -. moves to .-> AS
    LENS -. W2 lineage reads flow definitions as data .-> K
    KG -. generic pack .-> AS
    TA -. adapter notes .-> KG
```

## Exit Cost and Reversal Plan

- **Exit cost:** low. Contexts start as modules, so moving a context to its own repository later means moving a module and its CI, with ports and the TCK unchanged.
- **Reversal plan:** if a split repository proves unnecessary, merge it back into this repository as a module; the published event contracts in COPUR/agentops-choreography stay the shared language either way.

## Consequences

- **Fewer repositories now.** Contexts start as modules in this repository; a new repository is opened only when the context's first real build card arrives. This avoids empty repositories and duplicated CI.
- **Clear ownership.** The engine owns reading the engine (Ops Insight port and engine adapters). Surfaces stay thin and interchangeable. The CoE consumes, and does not duplicate, Ops Insight.
- **Python orchestrator untouched.** Because the Ops Insight Temporal adapter only reads Temporal, the current Python orchestrator gains stall detection without code changes.
- **Build order.** Ops Insight is the recommended first build card, after the stalled backlog; the designer and runtime follow.
- **Shared language.** CloudEvents schemas in `COPUR/agentops-choreography` are the contract between the engine, Agent Session, AOUI and the CoE; changes to them are versioned.
- **Governed model calls.** Agent Session cannot bypass model and effort selection, because every model call in a Turn goes through `COPUR/model-routing-governor`.
- **Knowledge placement.** Generic rules are maintained once by the standards owner (CoE); adapter-specific notes evolve with their adapter.
- **Future split.** The own Java engine adapter and Agent Session may move to their own repositories when their first build cards arrive; the ports and TCK make that move mechanical.
- **AOUI isolation.** AOUI depends only on this product's API, so an engine swap never changes AOUI.
