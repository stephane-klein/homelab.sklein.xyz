---
status: accepted
date: 2026-12-22
decision-makers:
  - Stéphane Klein
ai-assistants:
  - DeepSeek V4.1 Flash (OpenCode Go)
discussion: OpenCode session on 2026-12-21
---

# ADR 004 — Use RRF reranker for Hindsight

## Context and Problem Statement

One Hindsight memory bank made 107 rerank calls in 24 hours. Each call to
`cohere/rerank-4-fast` through OpenRouter costs $0.001. The reranker cost about
$0.11 per day, or about one third of the bank's daily cost. Most calls came
from automatic mental-model refreshes; recall made the rest.

The Hindsight API pod has a 1 GiB memory limit and a 2 CPU limit. It uses the
full image, but it does not load a local embedding or reranker model today.
The chart does not enable a model cache volume.

## Decision Drivers

- Remove a recurring external cost that is a large share of the bank cost.
- Keep memory and CPU use low for the 1 GiB pod.
- Keep recall useful and allow a simple rollback.
- Keep secrets only for services the deployment uses.

## Considered Options

- Option 1: keep the OpenRouter reranker.
- Option 2: use `rrf` in Hindsight.
- Option 3: use a local in-process reranker (`onnx`, `flashrank`, or `local`).
- Option 4: reduce mental-model refresh frequency and keep OpenRouter.

## Decision Outcome

Chosen option: "Option 2 — use `rrf` in Hindsight".

`HINDSIGHT_API_RERANKER_PROVIDER` is set to `rrf`. The OpenRouter model setting
and API key reference are removed from the deployment. The Gopass entry
`hindsight/openrouter` stays in place for a rollback.

`rrf` loads no model and calls no external service. Recall keeps the order
produced by the retrieval stages instead of a cross-encoder rerank.

### Consequences

- Good, because rerank calls no longer cost money or need the OpenRouter key.
- Good, because the API pod keeps its 1 GiB limit and uses no extra model
  memory.
- Good, because rollback needs only configuration and the existing Gopass
  entry.
- Bad, because recall may rank ambiguous semantic matches less well without a
  cross-encoder.
- Bad, because the LLM cost from automatic mental-model refreshes remains.

## Pros and Cons of the Options

### Option 1: keep the OpenRouter reranker

- Good, because recall keeps cross-encoder reranking.
- Bad, because the deployment pays $0.001 for each rerank call.

### Option 2: use `rrf`

- Good, because it has no external cost and needs no model or API key.
- Bad, because it does not rerank candidates by semantic relevance.

### Option 3: use a local in-process reranker

- Good, because it has no external cost and keeps semantic reranking.
- Bad, because it loads a model in the 1 GiB pod, and the current limit is too
  low for the full local PyTorch provider.
- Bad, because without a model cache volume the model is downloaded again on
  each pod restart.

### Option 4: reduce mental-model refresh frequency and keep OpenRouter

- Good, because recall keeps cross-encoder reranking.
- Good, because it also lowers LLM cost from mental-model refreshes.
- Bad, because the deployment still pays for rerank calls and keeps the
  OpenRouter key.

## More Information

- [Hindsight reranker configuration](https://github.com/hindsightai/hindsight/blob/v1.4.0/hindsight-docs/docs/developer/configuration.mdx)
- [Hindsight deployment values](../../helmfile/values/hindsight.yaml)
