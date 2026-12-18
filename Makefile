# Environment is explicit and defaults to staging. Prod is always deliberate:
#   make deploy ENV=production
ENV ?= staging
INVENTORY := inventories/$(ENV)/hosts.yml
VAULT := inventories/$(ENV)/group_vars/all/vault.yml

# Remote account: unset, so the SSH client resolves it from each dev's ~/.ssh/config and
# everyone acts under their own users.yml account. A fresh VPS has none of those accounts
# yet, so bootstrap it through the image's built-in one: make deploy BOOTSTRAP=1
BOOTSTRAP ?=
CONNECT := $(if $(BOOTSTRAP),-e ansible_user=ubuntu)

# Extra ansible-playbook flags. make eats anything starting with -- itself, so they have to
# come through a variable:  make deploy ENV=production ARGS="--tags backups"
ARGS ?=

.PHONY: deps lint check deploy ping vpn-profiles vault-edit vault-rekey breakglass-password \
	bg-status rollback switch-color

deps: ## Install pinned collections
	ansible-galaxy collection install -r requirements.yml -p ./.ansible/collections

lint: ## Run yamllint + ansible-lint
	yamllint .
	ansible-lint

check: ## Dry-run against $(ENV) (no changes applied)
	ansible-playbook -i $(INVENTORY) $(CONNECT) site.yml --check --diff $(ARGS)

deploy: ## Apply against $(ENV)
	ansible-playbook -i $(INVENTORY) $(CONNECT) site.yml $(ARGS)

vpn-profiles: ## Bring the OpenVPN client profiles back into ./vpn-clients (0600)
	ansible-playbook -i $(INVENTORY) $(CONNECT) vpn-profiles.yml $(ARGS)

ping: ## Connectivity check against $(ENV)
	ansible -i $(INVENTORY) $(CONNECT) all -m ping

vault-edit: ## Edit the $(ENV) encrypted secrets
	ansible-vault edit $(VAULT)

vault-rekey: ## Rotate the vault passphrase for the $(ENV) secrets
	ansible-vault rekey $(VAULT)

breakglass-password: ## Set or rotate the break-glass console password in the $(ENV) vault (hash only)
	./scripts/breakglass-password.sh $(VAULT)

# Blue-green (docs/blue-green.md). One Caddy reload each; refused if the target is unhealthy.
bg-status: ## Show which blue-green color is live on $(ENV) and how each answers
	ansible-playbook -i $(INVENTORY) $(CONNECT) rollback.yml -e bluegreen_status_only=true $(ARGS)

rollback: ## Send $(ENV) traffic back to the other blue-green color
	ansible-playbook -i $(INVENTORY) $(CONNECT) rollback.yml $(ARGS)

switch-color: ## Send $(ENV) traffic to COLOR=blue|green
	@test -n "$(COLOR)" || { echo "usage: make switch-color COLOR=blue|green [ENV=...]" >&2; exit 2; }
	ansible-playbook -i $(INVENTORY) $(CONNECT) rollback.yml -e bluegreen_switch_to=$(COLOR) $(ARGS)
