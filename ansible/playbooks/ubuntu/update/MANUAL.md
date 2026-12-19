---
tags: [area/ansible, type/manual]
---

# Ubuntu release upgrade, by hand

Moving a VM to the next Ubuntu Server LTS. The playbook next to this file only does package updates within a release.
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
