### Loki is a database for all your logs
It only will attach labels to logs to index logs, rather than index everything. Makes it more responsive and faster queries. The logs
are in a compressed format

### Promtail pushed to Loki (retired)
Replaced by Grafana Alloy (see the next section); Promtail is archived in `apps/docker/_sunset/promtail/`. It was designed to scrape logs from things like syslog
and push them into Loki.

Promtail looks at host it's installed on e.g. /var/logs

### How logs get in (since 2026-11-27)
Grafana Alloy reads each container's json-file log and pushes it to Loki: one Alloy on dock-prod (`apps/docker/alloy-dock-prod`), one on Athena (`apps/docker/alloy-athena`), one on the monitor VM next to Loki (`alloy` in `apps/docker/monitoring`). A service only needs the standard `logging:` block (`json-file` with `tag` and `labels`); copy it from any compose file. The Docker Loki plugin described under Installation below is retired and removed from both hosts: that part is history.

### Loki Storage
Filesystem isn't recommended in production but I use it. You can also send to something like S3 or off to TrueNAS

### Grafana Visualization
Grafana is the visualization piece we will integrate with

### Query Language
promql is pretty much logql so if you know promethesus queries, you'll be set


***


## Installation

> History: the Docker Loki plugin steps below are retired (see "How logs get in" above). Loki itself is part of the monitoring stack on the monitor VM (`apps/docker/monitoring/compose.yaml`, config `loki/config.yaml`) and deploys on merge through Semaphore `sops-deploy`. The Loki data source in Grafana is provisioned from `grafana/provisioning/datasources/prometheus-loki.yaml`, not added in the UI.

Docker Compose AND Helm available

#### Docker Compose
1. Edit docker-compose.yaml and config.yaml
2. On docker machines install the loki docker plugin
```
docker plugin install grafana/loki-docker-driver:3.3.2-arm64 --alias loki --grant-all-permissions
docker plugin ls
```
3. Attach labels to docker containers I want to ship to Loki in docker-compose.yaml
```
logging:
      driver: loki
      options:
        loki-url: "https://loki.hughboi.cc/loki/api/v1/push"
        loki-retries: 2
        loki-max-backoff: 800ms
        loki-timeout: 1s
        keep-file: "true"
        mode: "non-blocking"
```
4. Restart containers
5. Go to existing Grafana instance. Connections -> Data Sources -> Add Data Source -> Loki
connection: https://loki.hughboi.cc
6. You can now query and view logs 


***


## Machine2Machine Authentication via HTTP Basic Auth

> History: Authentik is retired (`apps/docker/_sunset/authentik/`), and this was never the running setup. Today Loki has no login: `loki.hughboi.cc` only admits the Talos nodes by address (`loki-senders-only` in `apps/docker/traefik/data/config.yaml`), and the Docker hosts push to `10.10.10.12:3100` directly.

Prerequisites: middleware created in traefik for Authentik
1. Uncomment Authentik label. Make sure it matches the middleware i have in traefik/config/middlewares.yaml
2. Go to Authentik -> Applications -> Providers -> New Provider
```
name: loki
Authorization flow: implicit-consent (Authorize Application)
Forward auth (single application)
External host: https://loki.hughboi.cc
```
3. Create a new application and select provider we just created
4. Under Applications -> Outposts add loki to 'Selected Applications' for the Outpost Proxy
5. Restart container and make sure when you go to https://fQDN you hit Authentik
6. Navigate to Directory -> Tokens and App passwords -> Create
```
identifier: loki
user: loki ### << create this first. We'll give privileges to just this application for security best practices
intent: App password
```
7. Then hit on the newly created identifier and hit copy token and you will see the random password
8. Test with Grafana. Test the Loki connection and I should get an authentication error now. 
9. Under the Authentication settings for Loki, select Basic authentication as the method and put in the user and password I just setup.
Hit save and test and make sure it works.
10. Change loki labels to send Basic Auth credentials
```
 logging:
      driver: loki
      options:
        loki-url: "https://hughboi:RANDOMLY_GENERATED_PASSWORD_FROM_AUTHENTIK@loki.hughboi.cc/loki/api/v1/push"
        loki-retries: 2
        loki-max-backoff: 800ms
        loki-timeout: 1s
        keep-file: "true"
        mode: "non-blocking"
```
With .env 
```
 logging:
      driver: loki
      options:
        loki-url: "https://${USER}:${PASS}@loki.hughboi.cc/loki/api/v1/push"
        loki-retries: 2
        loki-max-backoff: 800ms
        loki-timeout: 1s
        keep-file: "true"
        mode: "non-blocking"
```

<br>
**Currently using** (the `json-file` driver; Alloy reads the files and pushes to Loki)

```
logging:
  driver: json-file
  options:
    max-size: "20m"
    max-file: "3"
    tag: "{{.Name}}"
    labels: "com.docker.compose.project,com.docker.compose.service"
```

11. Restart container and check if you see logs