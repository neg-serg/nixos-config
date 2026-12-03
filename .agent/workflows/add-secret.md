______________________________________________________________________

## description: Add secrets with sops-nix

# Add Secret

Before any secret work, read `secrets/AGENTS.md` and obtain explicit user confirmation for the exact
operation. This gate covers key checks, SOPS inspection or editing, and re-encryption; do not
proceed until both conditions are met.

## Prerequisites

Confirm the Age key exists and is private without printing it:

```bash
test -r "$HOME/.config/sops/age/keys.txt" \
  && echo "Age key is present"
stat -c '%a %U %G %n' "$HOME/.config/sops/age/keys.txt"
```

## Steps

### 1. Create or edit secrets file:

```bash
sops secrets/my-secrets.sops.yaml
```

### 2. Add secret entry:

```yaml
my_secret: "secret-value-here"
api_key: "your-api-key"
```

### 3. Reference in Nix:

```nix
sops.secrets.my_secret = {
  sopsFile = ./secrets/my-secrets.sops.yaml;
  owner = "neg";
  mode = "0400";
};
```

### 4. Access in service:

```nix
environment.MY_SECRET_FILE = config.sops.secrets.my_secret.path;
```

## Inspect Without Decrypting

Use SOPS metadata checks. Never send plaintext to a terminal, transcript or log:

```bash
sops filestatus secrets/my-secrets.sops.yaml
```

Edit the file in place with `sops secrets/my-secrets.sops.yaml`; do not use `sops -d` for
inspection.

## Re-encrypt

Changing recipients is a key-rotation operation. Confirm the exact file and recipients with the
owner first, then run:

```bash
sops updatekeys secrets/my-secrets.sops.yaml
```

## Common Secret Types

| Type         | Usage              |
| ------------ | ------------------ |
| API keys     | External services  |
| Passwords    | Database, services |
| SSH keys     | Git, automation    |
| Certificates | TLS, VPN           |
