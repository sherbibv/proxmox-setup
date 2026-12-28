# Ansible setup

The playbooks target the Proxmox host defined in `hosts` (`pve1`). The
inventory expects `proxmox_ip` and `proxmox_user` variables; keep them in the
encrypted `vault.yml` (or pass them with `-e`):

```bash
cd ansible
cp vault.yml vault.yml.bak   # optional backup before editing
ansible-vault edit vault.yml
ansible-playbook playbooks/powertop.yml --ask-vault-pass
```

Preview changes before applying them:

```bash
ansible-playbook --check --diff playbooks/powertop.yml --ask-vault-pass
```

Notes:

- `host_key_checking` is enabled. On a fresh controller, add the host key first
  with `ssh-keyscan -H <proxmox-ip> >> ~/.ssh/known_hosts`.
- The Powertop service runs `powertop --auto-tune` once at boot. The optional
  PCI device power/control command from the root README is host-specific and
  is not included in the generic `files/powertop.service`.
- `ansible-vault` requires the vault password; never commit the password file.
  Add `ansible/vault_pass*` and `*.retry` to your local ignore if you use them.
