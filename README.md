# PatchBix – Zabbix patch management for Windows and Linux (template, host dashboard, check scripts, Ansible)

**PatchBix** is **Zabbix patch management**: the update status and the updates of Windows and Linux servers, monitored and managed from Zabbix.

One Zabbix template – for **Zabbix 7.4 and Zabbix 8.0** – to see the **update status of all your Windows and Linux servers in one place**, with the **same keys on every OS**: how many updates are pending (security, critical, by severity, kernel, …), which ones, what was installed recently, whether a reboot is needed, when the host was last patched and with what result.

> **Update management fully controlled from Zabbix – no extra ports, no extra agent.**
> Everything goes over the existing **Zabbix agent communication** (the agent's active checks and zabbix_sender to the Zabbix server / proxy, port 10051 – the same connection the agent already uses). There is no inbound port to open on the hosts and no other management server or agent to install.
> From Zabbix you **see** the update status of every host and **manage** the updates with host macros: the **maintenance window and the update types** (`{$PATCH.CONF.WINDOW}`, for example `crit+sec Wed 03:30-05:30`), **turning the automatic updates on / off** (`{$PATCH.CONF.AUTO_UPDATE}`), **excluded updates** (`{$PATCH.CONF.EXCLUDE}`) and **reboot allowed** (`{$PATCH.CONF.REBOOT}`) – per host, per template or globally. The check script on the host installs the updates itself in the window and reports the result back to Zabbix.

![Host dashboard included in the template (sample data)](images/host_dashboard_1.png)

*Host dashboard **PatchBix - Patch management**, included in the template (sample data). More screenshots, including the global dashboard of all hosts, are in [Dashboards](#dashboards).*

## 🆕 What's new

- 🆕 **Zabbix 8.0**: the template is exported for Zabbix 8.0 too (`template_patchbix_8.0.yaml`), next to the Zabbix 7.4 template (`template_patchbix.yaml`) – the same items, triggers and dashboard. This version is published only here; the [Zabbix community templates](https://github.com/zabbix/community-templates) have the 7.4 template.
- 🆕 **Global dashboard for Zabbix 7.4 and 8.0**: the Python script [`dashboard/patchbix_dashboard.py`](dashboard/patchbix_dashboard.py) creates the global dashboard of all hosts together with its helper host and a read-only API user and token – see [Global dashboard](#global-dashboard--zabbix-74-and-80-python-script).
- 🆕 **Forced KB updates on Windows**: `{$PATCH.CONF.UPDATE_PACKAGE}` takes Windows KB numbers too (`KB5143580, KB5137282`). Each host installs right away only the KB numbers Windows Update offers to it and reports the others as not offered, so one list for all Windows versions can be set in the template. Linux ignores the KB numbers and Windows ignores the package names.
- 🚨 **Forced update for a critical vulnerability**: update just the affected packages on Linux right away from Zabbix (`{$PATCH.CONF.UPDATE_PACKAGE}`), with Ansible or on the host – also outside the maintenance window, without `AUTO_UPDATE` and also when they are excluded. The reboot runs right away or in the next maintenance window, after its updates. Shown on the host dashboard – see [Urgent update of a package](#urgent-update-of-a-package-critical-fix).
- 🚫 **Excluded updates**: updates and packages that are never installed (`EXCLUDE` / `{$PATCH.CONF.EXCLUDE}`), per host, per template or globally; pending updates that match are marked `(excluded)`.
- 🗓️ **Maintenance window on several days** (`Tue+Thu`), Linux updates **keep 3 kernels** (the running one and 2 fallback).
- 📈 Item **Updates: Actionable** (without definitions and drivers); the trigger *No updates installed* alerts only when security or critical updates are pending (`{$PATCH.LASTUPDATE.MAXAGE}` = 30d).
- 🪟 Windows: the result of the install run is saved and can be sent again (`-ResendInstall`); Microsoft Store app updates are left out of the update history.
- 🛡️ **Allowed hosts of the trapper items** are set in the template (`0.0.0.0/0,::/0`) – without them Zabbix 8.0 refuses the values of the hosts after the import.

## ✨ Highlights

- 🎛️ **Fully managed from Zabbix**: maintenance window and update types, automatic updates on / off, excluded updates and reboot – set as host macros in Zabbix, applied by the agent on the host within ~5 minutes. **No extra port** – it uses only the existing Zabbix agent / zabbix_sender communication to the Zabbix server or proxy.
- 🪟🐧 **One template for Windows and Linux**: Windows Update, apt (Debian, Ubuntu), dnf / yum (RHEL, Rocky, Alma, Oracle, Fedora). The same keys (`patch.*`), so dashboards, triggers and reports work the same for every OS.
- 📋 **Pending updates** by category (security, critical, bugfix, enhancement, kernel, definition, drivers, …) and **severity** (critical / important / moderate / low), plus the **list of pending updates**
- 📜 **Update history** like a log: what was installed / upgraded / removed and when (Windows Update history, apt history, rpm)
- 🔁 **Reboot required and why**, last reboot time, uptime
- 🛠️ **Last update installed** (detected on the host), result of the last install run (Ansible, the check script or your own job)
- 🗓️ **Maintenance window per host** (`patchbix.conf`): for example `3 03:00-05:00` = every Wednesday 03:00–05:00, plus **excluded updates** and **reboot allowed** – shown in Zabbix, used by the install job
- 🤖 **Optional automatic updates by the check script**: set a **maintenance window with update types** (for example `crit+sec * 02:00-03:00` = critical and security updates every night) and turn on `AUTO_UPDATE` – it installs those updates itself in the window (once per window), reboots when allowed and reports the result, no other tool needed. Set the windows first and turn the automatic updates on later, host by host; the default is check only.
- 🖥️ **OS name and version / kernel**, update source and its availability, **how updates are installed automatically** (disabled / OS security only / OS all / patch management), Windows Update service
- 📊 **Host dashboard** included in the template: tiles, pending updates list, update history, graphs by category and severity, install runs, patch settings
- 🚨 **Triggers**: critical / security updates pending, reboot required / pending too long, update source unavailable, check failed, install run failed, invalid maintenance window, OS and patch management both installing updates, **no data from a host**
- 🧰 **Works your way**: the check runs from cron / Task Scheduler (or the Zabbix agent) with zabbix_sender. Updates are installed by the **check script itself** (maintenance window), by **Ansible** (playbook included) or any other tool – or use **only the reporting** with the setup scripts.
- 🤝 **Support and complete deployment** available – see [Support](#support-deployment--custom-work).

## How it works

```mermaid
flowchart LR
    S["cron / Task Scheduler<br/>check every 12 h + after a reboot,<br/>auto update every 15 min"]
    subgraph Host["Windows / Linux host"]
        CF["patchbix.conf<br/>maintenance window + update types,<br/>EXCLUDE, REBOOT"]
        C["Check script<br/>patchbix-linux.sh<br/>patchbix-windows.ps1<br/><i>installs the update types of the<br/>maintenance window in it</i>"]
    end
    Z[("Zabbix server / proxy")]
    D["Host dashboard,<br/>triggers, history"]
    S ==> C
    CF --> C
    C ==>|"zabbix_sender<br/>patch.* + patch.install.*"| Z
    Z ==> D
    subgraph Opt["Optional"]
        A["Zabbix agent<br/>system.run"]
        AN["Ansible playbook<br/>or your update job"]
    end
    A -.->|starts the check| C
    AN -.->|"installs updates,<br/>runs the check"| C
    AN -.->|"zabbix_sender<br/>patch.install.*"| Z
```

1. **Check** (`patch.*` items) – the main path: cron / Task Scheduler runs the check script on the host every few hours and it sends everything with zabbix_sender, including the patch settings of the host (`patchbix.conf`).
2. **Install** (`patch.install.*` items): with a maintenance window and `AUTO_UPDATE="true"` the check script itself installs the update types of the window in it and sends the result. Optionally the updates can be installed by the Ansible playbook from this repository or by your own update job, which sends the result the same way.

By default the check script **only reports** (`AUTO_UPDATE` not set = false), see [Check only](#check-only-reporting) and [Patch settings](#patch-settings-maintenance-window-automatic-updates-excluded-updates-reboot).

## Contents

| File | Description |
|------|-------------|
| `template_patchbix.yaml` | Zabbix **7.4** export with the template `PatchBix - Patch management all OS` (items, triggers, host dashboard) |
| `template_patchbix_8.0.yaml` | The same template exported from Zabbix **8.0** |
| `dashboard/patchbix_dashboard.py`, `dashboard/template_patchbix_summary_7.4.yaml`, `dashboard/template_patchbix_summary_8.0.yaml` | Zabbix **7.4 / 8.0**: the script that creates the [global dashboard](#global-dashboard--zabbix-74-and-80-python-script) of all hosts, and the template of its summary host |
| `scripts/patchbix-windows.ps1` | Windows check script (PowerShell, Windows Update Agent API); optionally installs the updates (`-Update`, `-AutoUpdate`) |
| `scripts/patchbix-linux.sh` | Linux check script (bash, apt / dnf / yum); optionally installs the updates (`--update`, `--auto-update`) |
| `scripts/patchbix-setup-windows.ps1` | Setup on one Windows host without Ansible (menu: monitor / check / update / force): installs / updates the embedded check script, schedules it (Task Scheduler: check, check after a reboot, automatic update), writes `patchbix.conf`, installs the `UserParameter` for the host macros and runs the check |
| `scripts/patchbix-setup-linux.sh` | The same on Linux (cron) |
| `scripts/embed-check.sh` | Embeds the committed check scripts into the setup scripts |
| `ansible/check-windows.yml`, `ansible/check-linux.yml` | The check script and its schedule with Ansible, for many hosts at once |
| `ansible/patch-and-report.yml` | Ansible playbook: install updates on Windows and Linux, report to Zabbix |
| `ansible/update-package.yml` | Ansible playbook: [urgent update of named packages](#urgent-update-of-a-package-critical-fix) on Linux (critical fix), result to Zabbix |
| `ansible/inventory.example.ini` | Example inventory |
| [`old/`](old/README.md) | The original Windows only template `APP Winupdates check` (legacy) |

## Items

Values that exist on only one OS are kept too: on the other OS they are sent as `0` (for example *definition* on Linux, *kernel* on Windows). Values that can't be determined are not sent, so the item stays empty (for example severity on Ubuntu, because apt has no severity). On **Debian** the severity comes from [debsecan](https://packages.debian.org/stable/debsecan) (installed by the setup script and the playbook): the urgency of the CVEs fixed by a pending update, from the Debian security tracker – `high` = *Critical*, `medium` = *Important*, `low` = *Low*. A package with a fixed CVE counts as a security update. debsecan needs access to `security-tracker.debian.org` (`http_proxy` / `https_proxy` are used); the data is cached for 6 hours, without it the severity stays empty.

| Item | Key | Windows | Linux |
|------|-----|---------|-------|
| Updates: All | `patch.updates.all` | updates and drivers (not hidden) | packages to upgrade / install |
| Updates: Actionable | `patch.updates.actionable` | calculated: all without definitions and drivers | calculated: same as all |
| Updates: Security | `patch.updates.security` | Security Updates | security advisory (dnf / yum), `*-security` suite (apt) |
| Updates: Critical | `patch.updates.critical` | Critical Updates | security advisory with severity Critical (dnf / yum), CVE of urgency high (Debian + debsecan), not sent on Ubuntu |
| Updates: Bugfix / Enhancement | `patch.updates.bugfix`, `.enhancement` | Updates / Feature Packs | bugfix / enhancement advisory (dnf / yum), not sent on apt |
| Updates: Kernel | `patch.updates.kernel` | 0 | pending kernel packages |
| Updates: Held / hidden | `patch.updates.held` | hidden updates | `apt-mark hold`, versionlock |
| Updates: Definition, Service packs, Update rollups, Drivers, Upgrades | `patch.updates.definition`, `.servicepacks`, `.updaterollups`, `.drivers`, `.upgrades` | by classification | 0 |
| Severity: Critical / Important / Moderate / Low | `patch.updates.severity.critical`, `.important`, `.moderate`, `.low` | MSRC severity | advisory severity (dnf / yum), CVE urgency (Debian + debsecan), not sent on Ubuntu |
| Pending updates list | `patch.updates.list` | `[security] [Critical] KB… - title` | `[security] [Important] package version` |
| Update history | `patch.history` | Windows Update history (without definition updates and Microsoft Store app updates) | `/var/log/apt/history.log`, rpm install time |
| Reboot required / reason | `patch.reboot.required`, `patch.reboot.reason` | Windows Update, Component Based Servicing | `reboot-required`, `needs-restarting`, newer kernel installed |
| Last reboot time / time since | `patch.lastboot`, `patch.lastboot.age` | ✔ | ✔ |
| Last update installed / age / patch day | `patch.lastupdate.timestamp`, `.age`, `.patchday` | Windows Update history (without definition updates and Microsoft Store app updates) | detected on the host |
| OS family / name / version | `patch.os`, `patch.os.name`, `patch.os.version` | build with UBR | distribution, running kernel |
| Check script version | `patch.script.version` | `$ScriptVersion` in the script, for example `26.10.10` | `SCRIPT_VERSION` in the script |
| Update source / availability | `patch.source`, `patch.source.available` | Windows Update or `WSUS <server>`, search succeeded | package manager, repositories reachable |
| Automatic updates: 0 disabled, 1 OS security only, 2 OS all updates, 3 patch management (maintenance window and `AUTO_UPDATE="true"`), 4 OS + patch management, 5 Azure Update Manager (Azure Arc scheduled patching), 6 Azure + patch management, 7 SCCM / ConfigMgr (software updates enabled in the client), 8 SCCM + patch management | `patch.autoupdate` | policy `AUOptions 4` or no policy on a client (2); notify / download only, `NoAutoUpdate`, no policy on Windows Server (0); `AUTO_UPDATE` (3) | unattended-upgrades, dnf-automatic, yum-cron (1 / 2), `AUTO_UPDATE` (3) |
| Automatic updates detail | `patch.autoupdate.detail` | for example `Windows Update: download only, notify to install (AUOptions 3); WSUS http://wsus:8530 (approved updates only)` | for example `unattended-upgrades: security updates only`; with Azure Arc for example `Azure Update Manager (Arc connected): scheduled patching, last run 2026-09-29 03:32 (Security+Other, reboot IfRequired, 112 min, Success, installed 1)` |
| Windows Update service startup type | `patch.service.startup` | ✔ | not sent |
| Last check time / age / duration / result | `patch.check.timestamp`, `.age`, `.duration`, `.result` | ✔ | ✔ |
| Install run: time, age, status, result, count, failed, list | `patch.install.timestamp`, `.age`, `.status`, `.result`, `.count`, `.failed`, `.list` | install job, Ansible | install job, Ansible |
| Maintenance window / next window | `patch.maintenance.window`, `patch.maintenance.next` | `patchbix.conf` | `patchbix.conf` |
| Auto update by the check script (maintenance window and `AUTO_UPDATE="true"`) | `patch.autoupdate.config` | ✔ | ✔ |
| Config – the settings that are set, ✎ = host macro, ▤ = `patchbix.conf` | `patch.config.override` | `✎ window: crit+sec 1-7 02:00-03:00, ▤ reboot: false`; empty = nothing set | the same |
| Host macros delivered by the agent | `patch.config[…]` (agent item) | `OK, written / unchanged: …` or `ERROR: …` | the same |
| Excluded updates (config) / pending excluded | `patch.exclude`, `patch.updates.excluded` | KB or a part of the title | package names (wildcards) |
| Reboot allowed | `patch.reboot.allowed` | `patchbix.conf` | `patchbix.conf` |

**Triggers**: critical updates (High), no updates installed for `{$PATCH.LASTUPDATE.MAXAGE}` and security or critical updates pending (Warning), reboot pending for more than `{$PATCH.REBOOT.MAXAGE}` (Warning), update source unavailable (Warning), update check failed (Warning), Windows Update service disabled (Warning), last install run failed (Warning), invalid maintenance window (Warning); *disabled by default*: security updates (Warning), reboot required (Info), no data for `{$PATCH.NODATA}` (Warning), updates installed automatically by the OS and by patch management at the same time (Warning), no maintenance window configured (Info), updates available (Info), automatic updates disabled (Info). All triggers have the tag `service: patch-management`.

All times are sent as unix timestamps, so no time zone macros are needed. The patch day is stored in the host inventory field *Type (Full details)* and used in the trigger tag `UpdatePlan`, so you can filter problems by patch window.

## Dashboards

> 🕵️ The screenshots below show **sample data** (anonymized host names like *SRV-SQL-01* or *lnx-web-02.example.local*). In your Zabbix you see your own hosts; click a host to open its details and history.

### Host dashboard – part of the template ✅

The **host dashboard is included in the template** and is imported with it. Zabbix shows it for every host with the template (*Monitoring → Hosts → Dashboards → PatchBix - Patch management*), with the same widgets on Windows and Linux.

| Overview | Categories and severity | Installs and history |
|:---:|:---:|:---:|
| [![Host dashboard – overview](images/host_dashboard_1.png)](images/host_dashboard_1.png) | [![Host dashboard – categories and severity](images/host_dashboard_2.png)](images/host_dashboard_2.png) | [![Host dashboard – installs and history](images/host_dashboard_3.png)](images/host_dashboard_3.png) |

### Global dashboard – Zabbix 7.4 and 8.0 (Python script)

The global dashboard of all hosts is not part of the template: a template can't carry a global dashboard. It is created by the Python script [`dashboard/patchbix_dashboard.py`](dashboard/patchbix_dashboard.py) through the Zabbix API, the same way on **Zabbix 7.4 and 8.0**. Besides the template on the hosts, the dashboard uses:

- a **helper (summary) host** `PatchBix summary` (host group `PatchBix`) with aggregate items – hosts with pending / security / critical updates, compliance, reboot required, automatic updates and so on,
- the small template `PatchBix - Patch management summary` on it, which discovers by itself the OS versions, maintenance windows and check script versions of the hosts,
- a **read-only API user and token** for that template (only the API method `item.get`, no access to the UI).

The script creates all of it – the host, its items, the API user and token, the dashboard. You only import the summary template first.

| File | Contents |
|------|----------|
| `dashboard/patchbix_dashboard.py` | Creates or updates the summary host, the read-only API user with its token and the global dashboard `PatchBix` (Python 3.6+, no extra modules) |
| `dashboard/template_patchbix_summary_7.4.yaml` | The template `PatchBix - Patch management summary` for Zabbix **7.4** |
| `dashboard/template_patchbix_summary_8.0.yaml` | The same template for Zabbix **8.0** |

**Step by step:**

1. Import the main template if you haven't yet: `template_patchbix.yaml` (7.4) or `template_patchbix_8.0.yaml` (8.0).
2. Import the summary template for your version: `dashboard/template_patchbix_summary_7.4.yaml` or `dashboard/template_patchbix_summary_8.0.yaml` (*Data collection → Templates → Import*).
3. Create an API token of a **Super admin** user (*Users → API tokens → Create API token*). The script needs it to create the host, the user role, the user and the dashboard. You can delete this token after the script finishes – the dashboard doesn't use it.
4. Run the script on any machine that reaches the Zabbix frontend (Linux, Windows, the Zabbix server itself):

   ```bash
   export ZABBIX_URL=https://zabbix.example.com
   export ZABBIX_TOKEN=<API token of the Super admin>
   python3 dashboard/patchbix_dashboard.py --create-api-user
   ```

   On Windows (PowerShell):

   ```powershell
   $env:ZABBIX_URL = "https://zabbix.example.com"
   $env:ZABBIX_TOKEN = "<API token of the Super admin>"
   py dashboard\patchbix_dashboard.py --create-api-user
   ```

   The script:
   - reads the Zabbix version and checks that both templates are imported,
   - creates the host group `PatchBix` and the host `PatchBix summary` with the aggregate items and links the summary template to it,
   - with `--create-api-user` creates the role `PatchBix API read-only` (API method `item.get` only, no UI), the user group `PatchBix API` (no frontend access), the user `patchbix-api` and its token `PatchBix summary`, and stores the token in the secret macro `{$PATCH.API.TOKEN}` of the summary host,
   - sets `{$PATCH.API.URL}` of the summary host to the frontend URL,
   - creates the global dashboard `PatchBix` and prints its link.
5. If the Zabbix server reaches the frontend under another URL than you do (for example `http://localhost/zabbix`), add `--api-url http://localhost/zabbix/api_jsonrpc.php` – that is the URL the summary template calls.

Options worth knowing:

| Option | Meaning |
|--------|---------|
| `--group "Linux servers" --group "Windows servers"` | Only the hosts in these host groups (default: all hosts with the template) |
| `--name "Patch management"` | Another dashboard name (default `PatchBix`) |
| `--api-token <token>` | Use your own read-only token instead of `--create-api-user` |
| `--renew-api-token` | With `--create-api-user`: generate a new token also when the macro is already set |
| `--insecure` | Don't verify the TLS certificate of the frontend |

Running the script again is safe: it finds the host, the items, the user and the dashboard by name and updates them (the existing token is kept). Changes you make to the dashboard in the UI are overwritten by the next run.

The tiles fill in within 5 minutes (the interval of the aggregate items), the charts of the OS versions, maintenance windows and script versions after the first run of the item *Patch summary - API values* (every 30 minutes). **Zabbix 7.4** has no scatter plot widget, so the script leaves the chart *time since last update vs pending updates* out there; everything else is the same.

Need help with it? I'll set it up in your environment: 📧 [info@duprtech.sk](mailto:info@duprtech.sk)

| Overview | All hosts | Reboot and installs |
|:---:|:---:|:---:|
| [![Global dashboard – overview](images/global_dashboard_1.png)](images/global_dashboard_1.png) | [![Global dashboard – all hosts](images/global_dashboard_2.png)](images/global_dashboard_2.png) | [![Global dashboard – reboot and installs](images/global_dashboard_3.png)](images/global_dashboard_3.png) |

- **Overview**: hosts, compliance, hosts with pending / security / critical updates, reboot required, failed installs, no data, pending updates totals, hosts not updated for 45+ days, automatic updates off, update source down, average uptime and time since update; hosts by OS, update compliance, honeycomb of hosts by pending security updates; 1 year trends; patch management problems
- **All hosts**: one table of all Windows and Linux hosts – OS, pending updates by category, reboot, uptime, last update, automatic updates (0 disabled … 3 patch management, colored), update source, last check, check result, check script version, config (the settings that are set, `(macro)` = from the host macro), excluded updates
- **Reboot and installs**: longest uptime with the reboot reason, longest without installed updates, results of the last install runs

### Host dashboard pages

The template contains the dashboard **PatchBix - Patch management**, shown for every host with the template (*Monitoring → Hosts → Dashboards*):

| Page | Widgets |
|------|---------|
| **Overview** | Tiles: pending / security / critical / kernel / held updates, reboot required, last update installed, time since reboot, automatic updates, automatic updates detail, last check, check result. Pending updates list, update history (recent installs), graphs of pending updates and reboot / uptime (30 days), patch management problems; patch settings: maintenance window, next window, reboot allowed, excluded updates and how many pending updates they match; **Config** – the settings that are set (`(macro)` = from the host macro, empty = nothing set) and the result of the agent item for the host macros; **urgent package update** (Linux): the packages, the reboot after it (right away / in the maintenance window), the reboot scheduled for the maintenance window and the last install result |
| **Categories and severity** | Pie charts of pending updates by category and by severity, stacked graphs of both (90 days) |
| **Installs and history** | Last install run, status, installed / failed count, last update installed, last reboot, check script version; installed / failed updates per run and time since update / reboot (1 year); history of install runs, installed updates, OS version / kernel and check results |


## Requirements

- Zabbix server / proxy **7.4** or **8.0**, reachable from the hosts on port **10051** (zabbix_sender)
- **Windows**: Zabbix agent 2 (includes `zabbix_sender.exe`), Windows PowerShell 5.1
- **Linux**: `zabbix_sender` (package `zabbix-sender`), bash; `needs-restarting` (dnf-utils / yum-utils) on RHEL for the reboot check
- **Ansible** (optional): `zabbix_sender` on the controller, collection `ansible.windows` for Windows hosts
- The **host name in Zabbix** must match the `Hostname` in the agent config. When the config has no `Hostname` (for example `HostnameItem=system.hostname`), the scripts send `uname -n` (Linux) / the computer name (Windows), or set it yourself (`ZABBIX_HOST` / `-HostName`).

## Installation

### Zabbix
1. Import the template (*Data collection → Templates → Import*): `template_patchbix.yaml` on Zabbix 7.4, `template_patchbix_8.0.yaml` on Zabbix 8.0.
2. Link `PatchBix - Patch management all OS` to Windows and Linux hosts.

### Windows
1. Copy `scripts/patchbix-windows.ps1` to `C:\Program Files\Zabbix Agent 2\scripts\`.
2. Create a scheduled task (as SYSTEM), for example every 6 hours:
   ```powershell
   schtasks /Create /TN "PatchBix check" /SC HOURLY /MO 6 /RU SYSTEM /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"C:\Program Files\Zabbix Agent 2\scripts\patchbix-windows.ps1\""
   ```
3. Test it: `powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\Zabbix Agent 2\scripts\patchbix-windows.ps1"`. The update search can take a few minutes.

Parameters: `-SenderPath`, `-ConfigPath` (agent config with `Hostname` and `ServerActive`), `-ZabbixServer`, `-HostName`, `-HistoryLines` (default 50), `-IncludeDefinitionHistory`, `-PatchConfig` (default `patchbix.conf` next to the agent config), `-ShowConfig`, `-Update`, `-Force`, `-AutoUpdate`, `-ResendInstall`, `-ZabbixConfig`, `-InstallAgentConfig` (see [Patch settings](#patch-settings-maintenance-window-automatic-updates-excluded-updates-reboot)). The setup script below creates the tasks for you, including the automatic update task.

### Linux
1. Copy the script and make it executable:
   ```bash
   install -m 755 patchbix-linux.sh /usr/local/bin/patchbix-linux.sh
   ```
2. Run it from **cron as root** (root can refresh the package lists), for example `/etc/cron.d/patchbix`:
   ```
   0 */6 * * * root /usr/local/bin/patchbix-linux.sh >/dev/null 2>&1
   @reboot root sleep 300; /usr/local/bin/patchbix-linux.sh >/dev/null 2>&1
   # only needed for automatic updates (a maintenance window in /etc/zabbix/patchbix.conf)
   */15 * * * * root /usr/local/bin/patchbix-linux.sh --auto-update >>/var/log/patchbix-update.log 2>&1
   ```
3. Test it: `/usr/local/bin/patchbix-linux.sh`

Environment variables: `ZABBIX_SENDER`, `ZABBIX_CONF`, `ZABBIX_SERVER`, `ZABBIX_HOST`, `HISTORY_LINES` (default 50), `PATCH_CONF` (default `/etc/zabbix/patchbix.conf`), `PATCH_CONF_MACRO`. Options: `--show-config`, `--update`, `--force`, `--auto-update`, `--zabbix-config`, `--install-agent-config` (see [Patch settings](#patch-settings-maintenance-window-automatic-updates-excluded-updates-reboot)).

### Check only (reporting)

The check scripts **by default only read the update status and send it to Zabbix – they don't install or change anything** (on Linux they refresh the package lists, like the system does itself). Updates are installed only when you set a maintenance window in the [patch settings](#patch-settings-maintenance-window-automatic-updates-excluded-updates-reboot). So you can use them on their own:

- if you **only want the reporting**, because updates are installed by another tool (WSUS, SCCM, Intune, AWX, unattended-upgrades, dnf-automatic, …) or by hand,
- to **run the check more often** than your install job (for example every 4 hours, while patching runs once a month).

The setup scripts **`scripts/patchbix-setup-linux.sh`** and **`scripts/patchbix-setup-windows.ps1`** do everything on one host without Ansible. The check script is **embedded** in them, so they need no internet access – copy the file to the host or paste it into a root shell / PowerShell as administrator. A menu asks what to do:

| Choice | What it does |
|--------|--------------|
| **1 monitor** (default) | installs the check script, schedules it every 12 h (shifted by a fixed per-host offset of ±30 min, so the hosts don't run at the same time) and after a reboot, schedules the automatic update (it does nothing without a maintenance window and `AUTO_UPDATE="true"`), writes `patchbix.conf` (shows the current values and asks whether to keep them), installs the `UserParameter` for the [settings from Zabbix](#settings-from-zabbix-host-macros) and runs the check right away |
| **2 check** | runs the check now and shows the patch settings |
| **3 update** | installs the updates now – only in the maintenance window, without `EXCLUDE`, reboots when needed and `REBOOT="true"`, result to Zabbix |
| **4 force** | like 3, also outside the maintenance window |

**Running it again updates an installed host**: the check script, the schedule and new settings in `patchbix.conf` – the values already in the file are kept.

**Upgrade from the older names** (`zbx-patch-linux.sh`, `zbx-patch-windows.ps1`, `zbx-patch.conf`, before PatchBix 26.10.13): run the setup script or the Ansible playbook again. It moves `zbx-patch.conf`, the host macro and state files to the PatchBix names (the settings are kept) and removes the old UserParameter, cron / scheduled tasks and check script. The item keys (`patch.*`), the host macros (`{$PATCH.CONF.*}`) and the history in Zabbix don't change; import `template_patchbix.yaml` over the old template (it is renamed, the links stay).

**Windows** (PowerShell as administrator; needs the Zabbix agent 2 with `zabbix_sender.exe`):
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File patchbix-setup-windows.ps1
$env:PATCHBIX_MODE = 'update'; powershell.exe -NoProfile -ExecutionPolicy Bypass -File patchbix-setup-windows.ps1   # without the menu
```
Creates the scheduled tasks *PatchBix check* (also after a reboot) and *PatchBix auto update* (SYSTEM).

**Linux** (as root; installs `zabbix-sender` when missing, if the Zabbix repository is configured):
```bash
sudo bash patchbix-setup-linux.sh
sudo MODE=update bash patchbix-setup-linux.sh          # without the menu
sudo INTERVAL_HOURS=4 bash patchbix-setup-linux.sh     # check every 4 hours
curl -fsSL https://raw.githubusercontent.com/DuprTECH/PatchBix-Zabbix-Patch-Management-Windows-Linux/main/scripts/patchbix-setup-linux.sh | sudo bash   # no terminal: 1 monitor, settings kept / not set
```
Creates `/etc/cron.d/patchbix` (check, check after a reboot, auto update).

A newer check script can be used without a new setup script: put it to `/tmp/patchbix-linux.sh` (Windows: `%TEMP%` or `C:\Temp\patchbix-windows.ps1`) – it wins over the embedded one. After a change of the check scripts, `bash scripts/embed-check.sh` embeds the committed version into the setup scripts.

**Many hosts with Ansible**: `ansible/check-windows.yml` and `ansible/check-linux.yml` install the check script and the same schedule (the check script is downloaded on the controller, so the hosts don't need internet access). They don't write `patchbix.conf` – without it the hosts only report (create it with the setup scripts, with the [host macros](#settings-from-zabbix-host-macros) or by hand). They install the `UserParameter` for the host macros and restart the agent when it changed:
```bash
ansible-playbook -i inventory.ini ansible/check-linux.yml
ansible-playbook -i inventory.ini ansible/check-windows.yml -e zabbix_check_interval_hours=4
```

### Patch settings: maintenance window, automatic updates, excluded updates, reboot

Each host can have its own settings in **`patchbix.conf`** – Linux `/etc/zabbix/patchbix.conf`, Windows `<Zabbix agent folder>\patchbix.conf` (the same format on both):

```bash
# when and which updates the check script installs itself: "[<types>] <day> <HH:MM>-<HH:MM>", local time
# of the host, several separated by commas (installed only with AUTO_UPDATE="true")
#   types: * = all updates (also without types), crit = critical, sec = security, kernel = kernel packages (Linux),
#          def = definitions (Windows); several joined with +, for example crit+sec
#   day: 1-7 = Monday-Sunday (or Mon..Sun), a range 1-5 or Mon-Fri, * = every day, 2.3 = 2nd Wednesday of the month,
#        several days joined with + (Tue+Thu = Tuesday and Thursday)
#   an end lower than the start = the window ends the next day
MAINTENANCE_WINDOW="crit+sec * 02:00-03:00, * 6 03:00-06:00"   # critical + security every night, all on Saturday
# true = the check script installs the update types of the window itself in it; false = check only (default) -
# set the windows first and turn the automatic updates on later
AUTO_UPDATE="true"
# updates that are not installed, separated by commas
#   Linux: package names, wildcards allowed; Windows: KB number or a part of the title
EXCLUDE="kernel*, docker-ce"
# reboot after updates when needed: true / false (false = the reboot is only reported)
REBOOT="true"
# urgent update at the next automatic run, once per value (see below): Linux packages, Windows KB numbers
UPDATE_PACKAGE="openssl, libssl*"
# its reboot when needed: true = right away, false = in the maintenance window, after its updates (default), never
UPDATE_REBOOT="false"
```

- The **check scripts** send the settings to Zabbix (*Maintenance window*, *Next maintenance window*, *Auto update (maintenance window)*, *Excluded updates*, *Reboot allowed*) and mark the pending updates that match `EXCLUDE` with `(excluded)` (count in *Updates: Excluded*).
- **Automatic updates** (a maintenance window and `AUTO_UPDATE="true"`): the check script is also started every 15 minutes with `--auto-update` / `-AutoUpdate` (cron / task *PatchBix auto update*). Without them or outside the window it exits right away; in an open window it installs **the update types of the window** once per window, without `EXCLUDE`:

  | Type | Windows | Linux |
  |------|---------|-------|
  | `*` / `all` (also no type) | security, critical, update rollups, definitions, updates | everything (apt dist-upgrade, dnf / yum upgrade) |
  | `crit` | classification *Critical Updates* or MSRC severity *Critical* | dnf / yum: security advisories with severity *Critical*; Debian: packages with a fixed CVE of urgency *high* (debsecan); **Ubuntu: nothing** (apt has no severity) |
  | `sec` | *Security Updates* | security updates (apt security suite, dnf / yum `--security`) |
  | `kernel` | – | kernel packages |
  | `def` | definitions (Defender) | – |

  It sends the result to the `patch.install.*` items, sends the result to the `patch.install.*` items, reboots when needed and `REBOOT="true"` and checks again after the reboot. Log: `/var/log/patchbix-update.log`, `C:\ProgramData\patchbix\update.log`.
- **Install now by hand**: `patchbix-linux.sh --update` / `patchbix-windows.ps1 -Update` (only in an open window and its types; `--force` / `-Force` = all updates, also without a window or outside it). On Linux the install keeps **3 kernels** – the running one and 2 fallback (apt: `autoremove` doesn't remove them, dnf / yum: `installonly_limit=3`).
- **Windows first, automatic updates later**: a window without `AUTO_UPDATE="true"` installs nothing – it is only shown (Config, *Next maintenance window*). Turn the automatic updates on host by host with `AUTO_UPDATE="true"` in `patchbix.conf` or the host macro `{$PATCH.CONF.AUTO_UPDATE}` = `true`.
- Your **install job** reads the settings with `patchbix-linux.sh --show-config` / `patchbix-windows.ps1 -ShowConfig` – JSON with `maintenance_active` (the window is open now), `maintenance_types` (update types of the open window), `maintenance_next`, `exclude`, `reboot_allowed`, `auto_update`, `auto_update_blocked` and `config_summary`.
- **Nothing is set after the installation**: the setup scripts and the Ansible playbooks write `patchbix.conf` with the descriptions and the settings **commented out** – the host only reports (no automatic updates). A setting that is commented out is not set and its default applies: no window (no automatic updates), nothing excluded, `REBOOT="true"`. The setup scripts (choice 1 monitor) show the values already in the file and keep them, or ask for new ones (Enter = keep, `-` = not set), so running them again updates an installed host. Or just edit the file – the next run uses the new values – or set the [host macros](#settings-from-zabbix-host-macros) in Zabbix.

### Urgent update of a package (critical fix)

When a critical fix comes out, update just the affected packages on Linux right away – also outside the maintenance window, without `AUTO_UPDATE` and also when they are in `EXCLUDE`. Only installed packages are updated (with the dependencies they need); hosts without them report `not installed`. The result goes to the `patch.install.*` items (*Patch - Last install result*, e.g. `OK, changed 2 packages, reboot in the maintenance window 2026-11-21 03:00 (package update: openssl libssl*)`), then the check runs, so the dashboards show the new state.

| | How | Reboot when needed |
|---|---|---|
| **Zabbix** | host macro `{$PATCH.CONF.UPDATE_PACKAGE}` = `openssl, libssl%` – done at the next automatic run (cron every 15 min), once per value | `{$PATCH.CONF.UPDATE_REBOOT}`: `true` = right away, `false` = in the maintenance window where the updates run, after them (default), `never` = only report it |
| **Ansible** | `ansible-playbook -i inventory.ini ansible/update-package.yml -e packages=openssl` (`-l web01` to limit the hosts) | `-e patch_reboot=true` / `false` (default) / `never`; with `true` the playbook waits for the host |
| **On the host** | `patchbix-linux.sh --update-package "openssl, libssl*"` | `--reboot true` / `false` / `never` (default `UPDATE_REBOOT`) |

- **Reboot in the maintenance window** (`false`): the package is updated right away, the reboot waits for the maintenance window where the updates normally run (`MAINTENANCE_WINDOW` / `{$PATCH.CONF.WINDOW}`): the update run of the window installs its updates and then reboots once. Without `AUTO_UPDATE` (nothing is installed in the window) the host reboots when the window opens. Without a window the reboot is only reported (*reboot by hand*). A reboot in the meantime cancels it.
- **Once per value**: the macro stays set, but the update runs only once for it. To run the same packages again, clear the macro, wait 15 minutes and set it again (or change the value).
- The macros need the `UserParameter` of check script 26.11.18 or newer (Windows: 26.12.14) – run the setup script / playbook again on the hosts (it updates it and restarts the agent).

#### Windows: forced KB updates

On Windows the same macro takes **KB numbers**: `{$PATCH.CONF.UPDATE_PACKAGE}` = `KB5143580, KB5137282`. The next run of the task *PatchBix auto update* (every 15 min) installs right away only these updates. It installs them also outside the maintenance window, without `AUTO_UPDATE`, when they are in `EXCLUDE` and when they are hidden. Windows Update offers each KB only to the Windows versions it is for, so you can put the KB numbers for all versions into one value, for example in the template:

```
KB5137289, KB5137290, KB5137295, KB5137287, KB5137284, KB5137282, KB5143582, KB5143581, KB5143584, KB5143580, KB5143588
```

- The result is in *Patch - Last install result*, for example `OK, installed 2, failed 0, reboot in the maintenance window 2026-12-15 04:00 (KB update: KB5137289 … KB5143588, not offered (installed or not for this Windows): KB5137290 …)`.
- KB numbers that are already installed or are for another Windows version show as *not offered*. Hotpatch KBs are offered only to hotpatch-enrolled hosts; the others get the normal cumulative update.
- Linux hosts ignore the KB numbers, and Windows hosts ignore the package names, so one value works for all hosts.
- The reboot works as on Linux (`{$PATCH.CONF.UPDATE_REBOOT}`). By default the host reboots in its maintenance window, after the update run of the window.
- By hand on the host: `patchbix-windows.ps1 -UpdatePackage "KB5143580, KB5137282" [-Reboot true|false|never]`.

### Settings from Zabbix (host macros)

The same settings can be set in Zabbix, per host (or in a template linked to a group of hosts), without access to the host – only the Zabbix agent is needed:

| Macro | Overrides | Values |
|-------|-----------|--------|
| `{$PATCH.CONF.AUTO_UPDATE}` | `AUTO_UPDATE` | `true` / `false` – the automatic updates in the window |
| `{$PATCH.CONF.WINDOW}` | `MAINTENANCE_WINDOW` | `all Wed 03:00-05:00`, `all Tue+Thu 03:00-05:00`, `all Mon-Fri 03:00-05:00`, `crit+sec 1-7 02:00-03:00, all Sat 03:00-06:00`; **`all` = all update types, `1-7` = every day, `Tue+Thu` = Tuesday and Thursday** (the agent doesn't allow `*`), `none` = no window |
| `{$PATCH.CONF.EXCLUDE}` | `EXCLUDE` | `kernel%, docker-ce` – **`%` = wildcard** (the agent doesn't allow `*`), `none` = nothing excluded |
| `{$PATCH.CONF.REBOOT}` | `REBOOT` | `true` / `false` |
| `{$PATCH.CONF.UPDATE_PACKAGE}` | `UPDATE_PACKAGE` | Linux: `openssl, libssl%`, Windows: `KB5143580, KB5137282` – [urgent update](#urgent-update-of-a-package-critical-fix) at the next automatic run, `%` = wildcard |
| `{$PATCH.CONF.UPDATE_REBOOT}` | `UPDATE_REBOOT` | `true` = reboot right away, `false` = in the maintenance window (default), `never` |

> ⚠️ **No `*` in the macros.** The Zabbix agent (`UnsafeUserParameters=0`) refuses the whole item when a macro value has `*` (or `"` `'` `$` `;` `|` `#` …): the item *Patch - Settings from host macros (agent)* becomes *not supported* with `Character "*" is not allowed` and **none of the macros of the host get to it** – also not `{$PATCH.CONF.AUTO_UPDATE}`, so the host stays at check only. Use `all` for the update types, `1-7` (or `Mon-Sun`) for every day and `%` as the wildcard in `{$PATCH.CONF.EXCLUDE}`. In `patchbix.conf` `*` works.

How it works:

1. The agent item *Patch - Settings from host macros (agent)* (active, every 5 min) has the macros in its key – the Zabbix server puts their values of the host into the key, so the agent gets them.
2. The `UserParameter` `patch.config` runs the check script with `--zabbix-config` / `-ZabbixConfig`: it validates the values and writes the set (non empty) ones to **`patchbix-from-zbx-host-macro.cache`** next to `patchbix.conf` – only when they changed. **`patchbix.conf` is never changed from Zabbix**; an invalid value writes nothing (the item shows `ERROR: …` and the trigger *Patch settings in the host macros are invalid* fires).
3. The check script (cron / Task Scheduler) reads `patchbix.conf` and then the `.cache` file – **a key from the macros wins**, an empty macro leaves `patchbix.conf` in effect. When the macro values change, the check script sends the settings to Zabbix right away (`--send-config` / `-SendConfig` in the background), so the dashboards show them within about 5 minutes – not only after the next check. The item *Patch - Config* (`patch.config.override`) and the **Config** column / tile of the dashboards show only the settings that are set, ✎ = from the host macro, ▤ = from `patchbix.conf`, for example `✎ window: crit+sec 1-7 02:00-03:00, ▤ reboot: false`. Empty = nothing set, the defaults apply (no automatic updates). The check script sends `[S]` / `[C]`, the preprocessing of the item replaces them with the symbols.

The setup scripts and the Ansible playbooks install the `UserParameter` with `patchbix-linux.sh --install-agent-config` / `patchbix-windows.ps1 -InstallAgentConfig`: a file `patchbix-userparameter.conf` in the agent `Include` folder (the main agent config gets an `Include` line only when it has none), the `.cache` file writable by the agent (Linux `root:zabbix 0664`), and a restart of the agent – only when something changed; when the agent doesn't start afterwards, the changes are undone. Without the `UserParameter` the agent item is *not supported* and `patchbix.conf` alone applies.

### Zabbix agent instead of cron / Task Scheduler (optional)
The item *Patch - Run update check* (disabled) starts the script through the agent with the command in `{$PATCH.CHECK.CMD}` (needs `AllowKey=system.run[*]`). The default is the Linux script; on Windows hosts set the host macro to `start /low powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\Zabbix Agent 2\scripts\patchbix-windows.ps1"`. Running the Linux script as the zabbix user can't refresh the package lists, so cron as root is recommended.

### Ansible (optional)
1. Copy `ansible/inventory.example.ini` to `inventory.ini` and fill in your hosts.
2. Set `zabbix_server` in the playbook (or with `-e zabbix_server=…`).
3. Run:
   ```bash
   ansible-galaxy collection install ansible.windows
   ansible-playbook -i inventory.ini ansible/patch-and-report.yml
   ansible-playbook -i inventory.ini ansible/patch-and-report.yml -e patch_reboot=false   # no automatic reboot
   ```
The playbook patches 25 % of the hosts at a time (`patch_serial`), reboots when needed (`patch_reboot`), sends the result to the `patch.install.*` items and runs the check script again, so the dashboard shows the new state right away. It doesn't use `patchbix.conf` – for maintenance windows and exclusions per host use `AUTO_UPDATE="true"`, or read the settings in your own playbook with `--show-config` / `-ShowConfig`. With `-e zabbix_keys=legacy` (or `both`) it sends to the legacy Windows template in [`old/`](old/README.md).

## Macros

| Macro | Default | Description |
|-------|---------|-------------|
| `{$PATCH.NODATA}` | `2d` | Alert when the check script sends no data for this time |
| `{$PATCH.REBOOT.MAXAGE}` | `7d` | Alert when a reboot is pending for this time |
| `{$PATCH.LASTUPDATE.MAXAGE}` | `30d` | Alert when no updates were installed for this time and security or critical updates are pending (drivers, definitions and other updates alone do not alert) |
| `{$PATCH.CHECK.CMD}` | `/usr/local/bin/patchbix-linux.sh` | Command of the agent item *Patch - Run update check* |
| `{$PATCH.CONF.WINDOW}`, `{$PATCH.CONF.AUTO_UPDATE}`, `{$PATCH.CONF.EXCLUDE}`, `{$PATCH.CONF.REBOOT}` | empty | Patch settings from Zabbix, override `patchbix.conf` – see [Settings from Zabbix](#settings-from-zabbix-host-macros) |
| `{$PATCH.CONF.UPDATE_PACKAGE}`, `{$PATCH.CONF.UPDATE_REBOOT}` | empty | [Urgent update](#urgent-update-of-a-package-critical-fix) (Linux packages, Windows KB numbers) and its reboot (`true` = right away, `false` = in the maintenance window) |

## Notes

- **Test on a few hosts first**, especially on your distributions and Windows versions.
- *Security* on Linux: on Debian / Ubuntu the packages from a `*-security` suite, on RHEL the packages with a security advisory (`updateinfo`).
- The Windows update categories are detected by their classification ID, so it works on Windows in any language.
- The patch day is the day of the **last package change** on the host, so manual installs or daily unattended-upgrades move it too.
- Text items (OS, update source, lists, history, settings) drop unchanged values, but keep one at least every **6 hours** (*Discard unchanged with heartbeat 6h*). Dashboards and the API show the last value only from the last 24 hours (*Max history display period*), so a longer heartbeat would leave the columns empty. If you run the check less often than every 24 hours, raise *Administration → General → GUI → Max history display period*.
- **Zabbix maintenance with *No data collection*** drops everything the host sends in it, also the install run result – and zabbix_sender still answers `processed`. Don't put the maintenance windows of PatchBix into such a maintenance; use *With data collection* (the problems are still suppressed). On Windows the result of the last install run is saved in `C:\ProgramData\patchbix\install-result.json` and the response of zabbix_sender in `update.log`; `patchbix-windows.ps1 -ResendInstall` sends the result again, with the time of the run. The install run widgets of the host dashboard (*Last install run*, *Install status*, *Installed / Failed (last run)*) use the aggregation *last* over 90 days, so the result of the last install run stays visible until the next one, even with weekly or monthly maintenance windows. Do the same in your own dashboards for the `patch.install.*` items (*Aggregation function: last*, *Time period: now-90d*).
- **Allowed hosts of the trapper items**: the template sets them to `0.0.0.0/0,::/0` (any host). Zabbix 8.0 imports trapper items without this field with `{$TRAPPER.ALLOWED_HOSTS}` (global default `127.0.0.1,::1`) – then the server refuses everything the hosts send (zabbix_sender: `processed: 0; failed: N`). Restrict it to your networks in the template if you want.

## Support, deployment & custom work

🤝 **I provide support for this solution, including a complete deployment** in your environment: Zabbix template and dashboards, check scripts on Windows and Linux hosts, scheduling, Ansible patching with reporting, and the global dashboard of all hosts.

Need something extra? I can extend or customize it for your company's needs, for example approval workflows, staged rollouts, reporting or integration with WSUS, SCCM, Intune or AWX. Feel free to get in touch: 📧 [info@duprtech.sk](mailto:info@duprtech.sk)

If this work makes sense to you, give the repo a ⭐ star or support me on Ko-fi ☕

I'm adding more tools and templates over time, so feel free to [follow me on GitHub](https://github.com/DuprTECH) to see what's new.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/duprtech)

## License

[MIT](LICENSE)
