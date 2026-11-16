# Put UCF online

UCF runs on the EstenLab server, at **https://ucf.estenlab.com**.
It has its own user, database and service, next to EstenLab.

## First time

1. **On the server,** download the setup script and run it:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/joseph-ndichu/Unified-Control-Framework/main/deploy/setup.sh -o /tmp/ucf-setup.sh
   ```
   ```bash
   sudo bash /tmp/ucf-setup.sh
   ```
   At the end it asks you to make your admin account.

2. **In Cloudflare > DNS,** add a record:
   - Type `A`, name `ucf`, your server's IP address, **Proxied** (orange cloud)

3. Open https://ucf.estenlab.com. Create an account to test it.

## Update to the latest version

```bash
sudo bash /opt/ucf/deploy/update.sh
```

## Good to know

- New accounts can read everything but not edit. Only admins can edit.
- The admin page is at https://ucf.estenlab.com/admin
- The database is backed up every night to `/var/backups/ucf` (two weeks kept).
- See what the back end is doing: `sudo journalctl -u ucf -f`
- Restart it: `sudo systemctl restart ucf`
- If the page shows Cloudflare error 526, the certificate does not cover
  `ucf.estenlab.com`. Check it with
  `sudo openssl x509 -in /etc/caddy/origin.pem -noout -ext subjectAltName`.
  It must list `*.estenlab.com`.
