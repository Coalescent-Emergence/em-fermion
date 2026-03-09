# em-fermion Makefile
# Canonical command interface for deploying em-fermion components.
# All deploy targets use --reuse-values --set image.tag= pattern to avoid
# Helm stored-state overrides. Never run bare helm upgrade.

SHELL := /bin/bash

# Default namespace assignments
NS_LLM_RUNTIME := llm-runtime
NS_FERMION := fermion

# em-infra chart paths (relative from em-infra root)
CHART_LLAMA_CPP := k8s/charts/llama-cpp
CHART_LITELLM := k8s/charts/litellm
CHART_PICOCLAW := k8s/charts/picoclaw
CHART_MEMU := k8s/charts/memu

.PHONY: help deploy-llama-cpp deploy-litellm deploy-picoclaw deploy-memu status

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-25s\033[0m %s\n", $$1, $$2}'

deploy-llama-cpp: ## Deploy llama.cpp server (TAG required)
	@test -n "$(TAG)" || (echo "ERROR: TAG is required. Usage: make deploy-llama-cpp TAG=latest" && exit 1)
	helm upgrade --install llama-cpp $(CHART_LLAMA_CPP) \
		--namespace $(NS_LLM_RUNTIME) --create-namespace \
		--reuse-values --set image.tag=$(TAG)
	@echo "Deployed llama-cpp with tag $(TAG)"
	@helm get values llama-cpp -n $(NS_LLM_RUNTIME) | grep tag

deploy-litellm: ## Deploy LiteLLM proxy (TAG required)
	@test -n "$(TAG)" || (echo "ERROR: TAG is required. Usage: make deploy-litellm TAG=latest" && exit 1)
	helm upgrade --install litellm $(CHART_LITELLM) \
		--namespace $(NS_LLM_RUNTIME) --create-namespace \
		--reuse-values --set image.tag=$(TAG)
	@echo "Deployed litellm with tag $(TAG)"
	@helm get values litellm -n $(NS_LLM_RUNTIME) | grep tag

deploy-picoclaw: ## Deploy PicoClaw agent gateway (TAG required)
	@test -n "$(TAG)" || (echo "ERROR: TAG is required. Usage: make deploy-picoclaw TAG=latest" && exit 1)
	helm upgrade --install picoclaw $(CHART_PICOCLAW) \
		--namespace $(NS_FERMION) --create-namespace \
		--reuse-values --set image.tag=$(TAG)
	@echo "Deployed picoclaw with tag $(TAG)"
	@helm get values picoclaw -n $(NS_FERMION) | grep tag

deploy-memu: ## Deploy memU memory layer (TAG required)
	@test -n "$(TAG)" || (echo "ERROR: TAG is required. Usage: make deploy-memu TAG=latest" && exit 1)
	helm upgrade --install memu $(CHART_MEMU) \
		--namespace $(NS_FERMION) --create-namespace \
		--reuse-values --set image.tag=$(TAG)
	@echo "Deployed memu with tag $(TAG)"
	@helm get values memu -n $(NS_FERMION) | grep tag

status: ## Show status of all em-fermion components
	@echo "=== llm-runtime namespace ==="
	kubectl get pods,svc -n $(NS_LLM_RUNTIME) 2>/dev/null || echo "Namespace $(NS_LLM_RUNTIME) not found"
	@echo ""
	@echo "=== fermion namespace ==="
	kubectl get pods,svc -n $(NS_FERMION) 2>/dev/null || echo "Namespace $(NS_FERMION) not found"
