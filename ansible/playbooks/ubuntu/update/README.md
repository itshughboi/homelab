### Running Playbook

1. From the Mac, in the repo. There is no Semaphore template for this playbook and it is not scheduled yet (see the note at the top of `.gitea/workflows/scheduled.yaml`). It targets `all` hosts and reboots a host when the update needs it, so limit it:
```
(cd ansible && ansible-playbook playbooks/ubuntu/update/update.yaml -l dock-prod)
```
The inventory, the key and the shared variables come from `ansible/ansible.cfg` and `ansible/inventories/`; the per-playbook `inventory.ini` is retired (`ansible/playbooks/_sunset/old-inventories`).

***


### Manual Commands to update to newest Ubuntu Server LTS
1. Backup data
2. Update current version
```
sudo apt update
sudo apt upgrade
sudo apt dist-upgrade
```

3. Install update manager
```
sudo apt install update-manager-core
```

4. Check curent distribution
```
lsb_release -a
```

5. Upgrade:
```
sudo do-release-upgrade -d
```

7. Follow on-screen instructions
8. Cleanup
```
sudo apt autoremove
sudo apt clean
```
