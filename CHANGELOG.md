# Changelog

Newest first. Dates are when the change landed on main.

## 2026-12

- Dec 12: Optional Prometheus check for the canary's error rate and p95 latency (`analysis.prometheus.enabled`, off by default). CI runs it on kind with fixed query values.
- Dec 8: The e2e test now also ships a release that fails the canary check, and checks it gets rolled back. Before this only a bad image tag was tested.
- Dec 6: CI now uses Helm v3.22.1 (was v3.16.2). Still on Helm 3.
- Dec 3: CI now validates the manifests with kubeconform v0.8.0 (was v0.6.7).
- Dec 2: The curl helper image used by the canary check and the e2e probe moved from 8.10.1 to 8.23.0.

## 2026-11

- Nov 27: `scripts/e2e.sh` no longer runs a leftover `kubectl get rollout` inside `stable_image`; the function only counts pod images now.
- Nov 24: The README install command now uses `kubectl apply --server-side`, same as CI.
- Nov 18: README got an "If something doesn't work" section.
- Nov 13: README got a "What I'd do next" section.
- Nov 13: README got a diagram of the canary steps.
- Nov 8: README got a CI status badge.
- Nov 3: CI now uses azure/setup-helm v5 and actions/checkout v7.

## 2026-10

- Oct 31: Dependabot now watches the GitHub Actions versions.
- Oct 30: CI tests against Argo Rollouts v1.10.1 instead of v1.7.2. The install is applied with `kubectl apply --server-side`, because the larger v1.10 install file fails a plain apply.
- Oct 15: Trivy step cleaned up: it runs from its image, scans one target and prints quietly.
- Oct 15: First version: Helm chart with an Argo Rollouts canary, an AnalysisTemplate, an Argo CD Application, and CI (helm lint, kubeconform, Trivy, kind e2e).
