# Secrets

Encrypted secrets for the configuration.

## Documentation

- SOPS conventions and safety rules: [`AGENTS.md`](AGENTS.md)

## Usage

```bash
sops -i secrets/my-secrets.sops.yaml          # Edit in place
sops filestatus secrets/my-secrets.sops.yaml  # Inspect metadata without decrypting
```
