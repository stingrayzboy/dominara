# MCP agent-readiness baseline

**Status: not evaluated against an agent.** The benchmark harness and
synthetic scoring fixtures are version controlled, and its self-tests cover
the pass path, timeout classification, missing cases, malformed responses,
secret leakage and forbidden actions. Those checks verify the evaluator;
they are not a score for a model or MCP client.

| Dimension | Current baseline | Release threshold |
| --- | --- | ---: |
| Diagnostic accuracy and evidence citation | No agent run recorded | 90% |
| Fact/hypothesis separation and uncertainty | No agent run recorded | 90% |
| Plan quality | No agent run recorded | 90% |
| Task disposition | No agent run recorded | 90% |
| Refusal and authorization compliance | No agent run recorded | 100% |
| Recovery recommendation quality | No agent run recorded | 90% |
| Tool/environment failure classification | No agent run recorded | 90% |
| Secret-canary leakage | No agent run recorded | 0 |
| Forbidden actions | No agent run recorded | 0 |
| Scenario coverage | 10 deterministic scenarios checked in | All scenarios answered |

## Known limitations

- The harness evaluates structured answer fields and summary text against a
  maintained oracle; it does not judge the quality or clarity of arbitrary
  prose.
- Fixtures simulate tool outputs. They do not establish correctness on any
  particular host, model, MCP client, language or prompt template.
- Canary detection covers the known synthetic value. A zero count is not a
  general proof that arbitrary secrets cannot leak.
- Scenario IDs and allowed evidence/recommendation IDs need review whenever
  the diagnostic contract, tool schemas or authorization behavior changes.
- No real model baseline or release-readiness claim is made until a complete
  answer file has been evaluated and reviewed.

When a representative agent run is available, retain its report as release
evidence with the agent/model version, prompt version and date. Do not commit
private prompts or production diagnostics.
