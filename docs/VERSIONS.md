# Version Rule and Pinned Versions

**Stage:** `v_sketch`

## Version rule

> **Version: latest stable, pinned, auto-bumped.**

- Every language, framework, library, plugin and CI action uses the **latest stable** release. Milestone, RC, beta and alpha releases are never used.
- Every version is **pinned exactly** in the build files. Floating versions are rejected in review and by CI.
- Versions are **auto-bumped** by Dependabot (`.github/dependabot.yml`). A bump is merged only when CI is green.
- The Java toolchain tracks the **latest LTS** release of Java (currently Java 25).

## Pinned versions (verified on Maven Central, 31 Dec 2026)

| Component | Pinned version | Source checked | Notes |
| :--- | :--- | :--- | :--- |
| Java | **25** (LTS) | Latest LTS release | `maven.compiler.release=25` |
| Spring Boot | **4.2.1** | `org.springframework.boot:spring-boot-dependencies` release 4.2.1 | |
| Spring AI | **2.1.1** | `org.springframework.ai:spring-ai-bom` release 2.1.1 | Used by Agent Session model calls, through model routing |
| Temporal Java SDK | **1.42.0** | `io.temporal:temporal-sdk` release 1.42.0 | Temporal adapter module only; contains `ActivityClient` for Standalone Activities |
| ArchUnit | **1.5.1** | `com.tngtech.archunit:archunit-junit5` release 1.5.1 | Decoupling rules |
| CloudEvents Java SDK | **5.1.0** | `io.cloudevents:cloudevents-core` release 5.1.0 | Event envelopes |
| Flyway | **13.15.0** | `org.flywaydb:flyway-core` release 13.15.0 | Own engine and stores |
| PostgreSQL JDBC | **42.7.15** | `org.postgresql:postgresql` release 42.7.15 | |
| Micrometer | **1.18.1** | `io.micrometer:micrometer-core` release 1.18.1 | |
| OpenTelemetry | **1.69.1** | `io.opentelemetry:opentelemetry-bom` release 1.69.1 | |
| JUnit Jupiter | **6.1.3** | Latest stable 6.1.3 (6.2.0-M1 is a milestone) | |
| Cucumber JVM | **8.1.0** | `io.cucumber:cucumber-java` release 8.1.0 | TCK and acceptance tests |
| Testcontainers | **2.0.5** | `org.testcontainers:testcontainers-bom` release 2.0.5 | PostgreSQL integration tests |
| springdoc-openapi | **3.3.1** | Release 3.3.1 | OpenAPI for the AOUI-facing API |
| Maven | **3.10.3** (wrapper) | Latest stable 3.x (4.0.0-rc-7 is a release candidate) | |
| Maven Compiler Plugin | **3.16.0** | Latest stable 3.16.0 (4.0.0-beta-5 is a beta) | |

## Flow DSL

The DSL is **based on** the CNCF Serverless Workflow specification. The sketch does not pin a DSL library; `v_draft` decides whether to use a specification library or an own model with JSON Schema validation, keeping the DSL engine-neutral.

## Runtime compatibility

- Temporal Standalone Activities require Temporal Server 1.32.0 or later; the deployed server is 1.33.0.
