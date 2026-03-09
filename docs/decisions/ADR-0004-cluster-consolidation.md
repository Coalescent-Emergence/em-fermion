# ADR-0004: Single GPU Worker Consolidation

- Status: Accepted
- Date: 2026-03-09
- Deciders: Josh (platform owner)

## Context

The current dev cluster runs on 2 Talos nodes:
- `dev-cp-1`: 2 vCPU, 4 GiB RAM — control plane
- `dev-worker-1`: 4 vCPU, 8 GiB RAM — all workloads

em-fermion requires GPU inference (llama.cpp with CUDA). The Proxmox host has a GTX 1060 Mobile (6 GiB VRAM, CUDA CC 6.1) available via VFIO passthrough, but the current `dev-worker-1` VM does not have GPU access.

The `em-infra` inventory already has a `dev-gpu-1` node definition (currently commented out) with GPU passthrough configuration.

## Decision

**Replace `dev-worker-1` with `dev-gpu-1` as the single worker node.** Additionally, downsize `dev-cp-1` from 4 GiB to 3 GiB to free RAM for the GPU worker.

### New Cluster Topology

| Node | Role | vCPU | RAM | GPU | PCI |
|------|------|------|-----|-----|-----|
| `dev-cp-1` | Control plane | 2 | 3 GiB | None | — |
| `dev-gpu-1` | Worker (all workloads) | 4 | 8 GiB | GTX 1060 6GB | `0000:01:00.0` |

### Migration Path

1. Downsize `dev-cp-1`: 4 GiB → 3 GiB in `inventory/dev/nodes.yaml`
2. Uncomment `dev-gpu-1` with 8 GiB RAM / 4 vCPU / 80 GB disk + GPU passthrough
3. Enable VFIO GPU bind on Proxmox host (`vfio-pci` for PCI `0000:01:00.0`)
4. Provision `dev-gpu-1` via Terraform + Talos machine config
5. Install NVIDIA device plugin DaemonSet for Talos
6. Drain `dev-worker-1` — workloads migrate to `dev-gpu-1`
7. Delete `dev-worker-1` after validation
8. Downsize PostgreSQL (→ 512Mi request / 1.5Gi limit) and MinIO (→ 256Mi / 512Mi)
9. Remove Loki + Jaeger; keep Prometheus + Grafana (saves ~1.5 GiB)

### RAM Budget After Consolidation

See `.github/copilot-instructions.md` for the full resource budget table. Summary:

- **Total requests**: ~2.5 GiB
- **Total limits**: ~4.3 GiB
- **Headroom**: ~3.7 GiB under 8 GiB ceiling

## Alternatives Considered

1. **Add `dev-gpu-1` as a third node**: Keeps `dev-worker-1` for non-GPU workloads. Rejected — Proxmox host has only 12 GiB total RAM; three VMs would over-commit.
2. **GPU passthrough on existing `dev-worker-1`**: Avoids new node, but `dev-worker-1` wasn't provisioned with VFIO and would need reprovisioning anyway. Cleaner to start fresh.
3. **No GPU — CPU-only inference**: Llama 3.2 3B on CPU would be ~10× slower, making interactive Telegram responses impractical (>30s per response).

## Consequences

### Positive
- GPU inference available for llama.cpp (and all future GPU workloads)
- Single worker simplifies scheduling — no pod affinity gymnastics
- RAM freed by dropping Loki/Jaeger (~1.5 GiB) and downsizing control plane (~1 GiB)
- Clean topology: control plane manages, GPU worker works

### Negative
- Single worker = no HA for workloads (acceptable for dev/personal cluster)
- GPU worker restart takes all workloads offline temporarily
- VFIO passthrough adds Proxmox host configuration (one-time)

## Verification

- [ ] `kubectl get nodes -o wide` shows `dev-cp-1` (3 GiB) + `dev-gpu-1` (8 GiB)
- [ ] `nvidia-smi` from a debug pod on `dev-gpu-1` shows GTX 1060
- [ ] NVIDIA device plugin reports `nvidia.com/gpu: 1` allocatable
- [ ] All existing workloads (PostgreSQL, MinIO, Kerrigan, kerrUI, Traefik, Prometheus, Grafana) running on `dev-gpu-1`
- [ ] `dev-worker-1` is deleted
- [ ] Total pod memory requests < 4 GiB

## Links

- [em-infra inventory: dev/nodes.yaml](../../em-infra/inventory/dev/nodes.yaml)
- [em-infra GPU provisioning docs](../../em-infra/docs/) (to be created during Phase 1)
