SafeNetic API server upload bundle

Upload the contents of this folder to /opt/safenetic on the Oracle Linux/Ubuntu VM, preserving the deploy/ folder. Do not upload Firebase service-account JSON keys into this folder.

On the VM, after uploading:
  sudo bash /opt/safenetic/deploy/setup.sh
  sudo bash /opt/safenetic/deploy/setup-tunnel.sh
  sudo systemctl start safenetic
  sudo systemctl status safenetic

The API service reads Firebase credentials from:
  /etc/safenetic/firebase-service-account.json

Keep that credential outside /opt/safenetic. The setup script expects the deploy/ directory to exist under /opt/safenetic and installs the systemd service from there.

Bundle contents:
  main.py                         FastAPI backend
  requirements.txt                Python dependencies
  check_db.py                     optional Firestore diagnostic utility
  deploy/setup.sh                 VM setup script
  deploy/setup-tunnel.sh          Cloudflare Tunnel setup script
  deploy/safenetic.service        systemd unit

Firebase Cloud Functions are a separate deployment and are not part of this VM upload. Deploy them from the repository's functions/ directory using Firebase CLI.
