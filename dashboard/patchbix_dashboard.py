#!/usr/bin/env python3
"""
patchbix_dashboard.py

Creates (or updates) a global Zabbix dashboard "PatchBix" for all hosts with the
template 'PatchBix - Patch management all OS' (Windows and Linux), through the Zabbix API.

What it creates:
  1. Host group "PatchBix" and host "PatchBix summary" with calculated
     (aggregate) items: number of hosts, hosts with pending / security / critical updates,
     reboot required, failed installs, no data, compliance %, sum of pending updates,
     average uptime, Linux / Windows hosts ... They feed the KPI tiles, the pie charts and the 1 year graphs.
     The template 'PatchBix - Patch management summary' (template_patchbix_summary_<version>.yaml, linked by the script)
     discovers by itself the items per OS version, maintenance window and check script version (Zabbix API
     item.get with a read-only token in {$PATCH.API.TOKEN}) - their pie charts select the items by name pattern.
  2. Dashboard "PatchBix" with pages:
     - Overview: KPI tiles, compliance gauge, pie charts of the OS versions, the compliance, the automatic
       updates, the maintenance windows (config) and the check script versions, honeycomb of hosts,
       1 year trends (hosts with / without updates, pending updates, compliance, reboot required, average
       uptime), scatter plot of the hosts (Zabbix 8.0 only), patch management problems
     - Hosts: table of all hosts (OS, pending updates by category, reboot, uptime,
       last update, automatic updates (0-4), last check, check result, check script version,
       settings that are set (✎ host macro, ▤ patchbix.conf),
       excluded updates)
       urgent update, its reboot and the reboot scheduled for the maintenance window
     - Reboot and installs: hosts sorted by uptime, last update age and failed installs; urgent package
       updates and the reboots scheduled for the maintenance window
     - Last updated: install runs (result, installed updates, reboot, update history of the host), failed
       install runs, all hosts by the last update installed on the host (by anyone: PatchBix, Azure, OS
       automatic updates, ...)

Changes made in the Zabbix UI are lost when the script runs again - put them into this script
(read the dashboard with dashboard.get and compare the widget fields).

Running it again updates the items and the dashboard (the dashboard is found by name).

Usage:
  1. Import the template for your Zabbix version (Data collection -> Templates -> Import):
     template_patchbix_summary_7.4.yaml or template_patchbix_summary_8.0.yaml
  2. Create an API token of a Super admin user (Users -> API tokens)
  3. Run:
  export ZABBIX_URL=https://zabbix.example.com
  export ZABBIX_TOKEN=<API token of a Super admin>
  python3 patchbix_dashboard.py --create-api-user
  python3 patchbix_dashboard.py --create-api-user --api-url http://localhost/zabbix/api_jsonrpc.php
  python3 patchbix_dashboard.py --group "Linux servers" --group "Windows servers"
  python3 patchbix_dashboard.py --name "Patch management - Linux" --group "Linux servers" \
      --summary-host "PatchBix summary - Linux"

Options:
  --url URL               Zabbix frontend URL (or ZABBIX_URL)
  --token TOKEN           API token (or ZABBIX_TOKEN)
  --group NAME            only hosts in this host group (repeatable; default: all hosts)
  --name NAME             dashboard name (default: PatchBix)
  --summary-host NAME     summary host name (default: PatchBix summary)
  --summary-group NAME    host group of the summary host (default: PatchBix)
  --nodata SECONDS        no data limit for the "no data" count (default: 172800 = 2 days)
  --maxage SECONDS        "no update installed" limit (default: 3888000 = 45 days)
  --api-url URL           frontend API URL as the Zabbix server sees it (summary template; default: --url)
  --api-token TOKEN       API token of a read-only user, stored as the secret macro {$PATCH.API.TOKEN}
  --create-api-user       create that read-only user and its token instead (needs the token of a Super admin):
                          role 'PatchBix API read-only' (type Super admin = sees all hosts, also in new host
                          groups; API method item.get only, no UI), user group 'PatchBix API' (no frontend
                          access), user 'patchbix-api' (--api-user), token 'PatchBix summary' -> {$PATCH.API.TOKEN}.
  --renew-api-token       with --create-api-user: generate a new token also when the macro is already set
  --also-page DASH/PAGE   also copy the Overview widgets to this page of another dashboard (repeatable)
  --insecure              don't verify the TLS certificate

Requirements: Python 3.6+ (no extra modules), Zabbix 7.4 or 8.0 with the templates
'PatchBix - Patch management all OS' and 'PatchBix - Patch management summary' imported.
The Zabbix version is read from the API: Zabbix 7.4 has no scatter plot widget, the script leaves it out there.
"""

import argparse
import json
import os
import ssl
import sys
import urllib.request

TEMPLATE_PROBLEM_TAG = ("service", "patch-management")

GREEN, ORANGE, RED, YELLOW, BLUE, CYAN = "388E3C", "F57C00", "C62828", "F9A825", "1E88E5", "00ACC1"
DARKRED, PURPLE, BROWN = "5B0E0E", "5E35B1", "B75F11"


# --------------------------------------------------------------------------------------
# API
# --------------------------------------------------------------------------------------
class ZabbixAPI:
    def __init__(self, url, token, insecure=False):
        self.url = url.rstrip("/")
        if not self.url.endswith("api_jsonrpc.php"):
            self.url += "/api_jsonrpc.php"
        self.token = token
        self.ctx = ssl._create_unverified_context() if insecure else None
        self.id = 0

    def call(self, method, params, auth=True):
        self.id += 1
        body = json.dumps({"jsonrpc": "2.0", "method": method, "params": params, "id": self.id}).encode()
        headers = {"Content-Type": "application/json-rpc"}
        if auth:
            headers["Authorization"] = "Bearer " + self.token
        req = urllib.request.Request(self.url, data=body, headers=headers)
        with urllib.request.urlopen(req, context=self.ctx, timeout=60) as resp:
            data = json.loads(resp.read().decode())
        if "error" in data:
            err = data["error"]
            raise RuntimeError("%s: %s %s" % (method, err.get("message"), err.get("data")))
        return data["result"]


# --------------------------------------------------------------------------------------
# Summary host with aggregate items
# --------------------------------------------------------------------------------------
def summary_items(flt, nodata, maxage):
    """(key, name, formula, value_type, units). value_type: 0 float, 3 unsigned."""
    # Hosts: only hosts that sent the check within the no data limit (stale or duplicate hosts are not counted).
    # Hosts with pending updates: patch.updates.actionable = all without definitions and drivers.
    f = lambda key: "/*/%s%s" % (key, flt)
    return [
        ("patch.summary.hosts", "Hosts", 'count(last_foreach(%s),"le",%d)' % (f("patch.check.age"), nodata), 3, ""),
        ("patch.summary.hosts.windows", "Windows hosts", "count(last_foreach(%s))" % f("patch.service.startup"), 3, ""),
        ("patch.summary.hosts.linux", "Linux hosts",
         "last(//patch.summary.hosts)-last(//patch.summary.hosts.windows)", 3, ""),
        ("patch.summary.hosts.updates", "Hosts with pending updates",
         'count(last_foreach(%s),"gt",0)' % f("patch.updates.actionable"), 3, ""),
        ("patch.summary.hosts.uptodate", "Hosts without pending updates",
         "last(//patch.summary.hosts)-last(//patch.summary.hosts.updates)", 3, ""),
        ("patch.summary.hosts.security", "Hosts with security updates",
         'count(last_foreach(%s),"gt",0)' % f("patch.updates.security"), 3, ""),
        ("patch.summary.hosts.critical", "Hosts with critical updates",
         'count(last_foreach(%s),"gt",0)' % f("patch.updates.critical"), 3, ""),
        ("patch.summary.hosts.reboot", "Hosts with reboot required",
         'count(last_foreach(%s),"eq",1)' % f("patch.reboot.required"), 3, ""),
        ("patch.summary.hosts.installfailed", "Hosts with failed last install run",
         'count(last_foreach(%s),"eq",1)' % f("patch.install.status"), 3, ""),
        ("patch.summary.hosts.nodata", "Hosts without update check data",
         'count(last_foreach(%s),"gt",%d)' % (f("patch.check.age"), nodata), 3, ""),
        ("patch.summary.hosts.outdated", "Hosts without installed updates for %d days" % (maxage // 86400),
         'count(last_foreach(%s),"gt",%d)' % (f("patch.lastupdate.age"), maxage), 3, ""),
        ("patch.summary.hosts.autoupdate.off", "Hosts with automatic updates disabled",
         'count(last_foreach(%s),"eq",0)' % f("patch.autoupdate"), 3, ""),
        ("patch.summary.hosts.source.down", "Hosts with update source unavailable",
         'count(last_foreach(%s),"eq",0)' % f("patch.source.available"), 3, ""),
        ("patch.summary.compliance", "Compliance (hosts without security updates)",
         "100*(last(//patch.summary.hosts)-last(//patch.summary.hosts.security))/last(//patch.summary.hosts)", 0, "%"),
        ("patch.summary.updates.all", "Pending updates (sum)", "sum(last_foreach(%s))" % f("patch.updates.all"), 3, ""),
        ("patch.summary.updates.security", "Pending security updates (sum)",
         "sum(last_foreach(%s))" % f("patch.updates.security"), 3, ""),
        ("patch.summary.updates.critical", "Pending critical updates (sum)",
         "sum(last_foreach(%s))" % f("patch.updates.critical"), 3, ""),
        ("patch.summary.uptime.avg", "Average uptime", "avg(last_foreach(%s))" % f("patch.lastboot.age"), 0, "uptime"),
        ("patch.summary.lastupdate.avg", "Average time since last update",
         "avg(last_foreach(%s))" % f("patch.lastupdate.age"), 0, "uptime"),
    ]


# Pie charts of values that change (OS versions, maintenance windows, check script versions): the items are
# discovered by the template 'PatchBix - Patch management summary' on the summary host (Zabbix API item.get + LLD),
# the pie charts select them by name pattern - new values appear without running this script
SUMMARY_TEMPLATE = "PatchBix - Patch management summary"
PATTERN_PIES = [
    # (name, data sets: [([item name patterns], base color - the items get its shades)])
    ("Hosts by OS version", [(["OS: Windows*"], "1E88E5"), (["OS: Debian*"], "C2185B"), (["OS: Ubuntu*"], "F57C00"),
                             (["OS: Red Hat*", "OS: Rocky*", "OS: AlmaLinux*", "OS: Oracle*", "OS: CentOS*", "OS: Fedora*",
                               "OS: openSUSE*", "OS: SUSE*"], "388E3C")]),
    ("Maintenance windows (config)", [(["Maintenance window: *"], "7B1FA2")]),
    ("Check script versions", [(["Script version: *"], "43A047")]),
]


def ensure_group(api, name):
    groups = api.call("hostgroup.get", {"filter": {"name": [name]}, "output": ["groupid"]})
    if groups:
        return groups[0]["groupid"]
    return api.call("hostgroup.create", {"name": name})["groupids"][0]


def ensure_summary_host(api, host, groupid):
    hosts = api.call("host.get", {"filter": {"host": [host]}, "output": ["hostid"]})
    if hosts:
        return hosts[0]["hostid"]
    print("Creating host '%s'" % host)
    return api.call("host.create", {
        "host": host,
        "groups": [{"groupid": groupid}],
        "description": "Aggregate patch management items for the dashboard (created by patchbix_dashboard.py).",
        "tags": [{"tag": "service", "value": "patch-management"}],
    })["hostids"][0]


def ensure_items(api, hostid, defs):
    existing = {i["key_"]: i["itemid"] for i in api.call("item.get", {
        "hostids": hostid, "output": ["itemid", "key_"], "search": {"key_": "patch.summary."}})}
    ids = {}
    for key, name, formula, value_type, units in defs:
        params = {
            # automatic updates: just the value (the legend of the pie chart)
            "name": name if key.startswith("patch.summary.autoupdate[") else "Patch summary - " + name,
            "params": formula,
            "units": units,
            "delay": "5m",
            "history": "90d",
            "trends": "365d",
            "tags": [{"tag": "service", "value": "patch-management"}],
        }
        if key in existing:
            api.call("item.update", dict(params, itemid=existing[key]))
            ids[key] = existing[key]
        else:
            print("Creating item '%s'" % key)
            ids[key] = api.call("item.create", dict(params, hostid=hostid, key_=key, type=15,
                                                    value_type=value_type))["itemids"][0]
    return ids


# --------------------------------------------------------------------------------------
# Widgets
# --------------------------------------------------------------------------------------
def fi(name, value):
    return {"type": 0, "name": name, "value": str(value)}


def fs(name, value):
    return {"type": 1, "name": name, "value": str(value)}


def fitem(name, itemid):
    return {"type": 4, "name": name, "value": str(itemid)}


def fgroup(name, groupid):
    return {"type": 2, "name": name, "value": str(groupid)}


def widget(wtype, name, x, y, w, h, fields):
    return {"type": wtype, "name": name, "x": x, "y": y, "width": w, "height": h, "view_mode": 0, "fields": fields}


def tile(name, itemid, x, y, w, h, thresholds=(), decimals=0, units=None, value_size=None):
    # Value only: the widget header shows the name
    fields = [fitem("itemid.0", itemid), fi("show.0", 2), fi("decimal_places", decimals)]
    if value_size:
        fields.append(fi("value_size", value_size))
    if units is not None:
        fields.append(fs("units", units))
    for i, (threshold, color) in enumerate(thresholds):
        fields += [fs("thresholds.%d.color" % i, color), fs("thresholds.%d.threshold" % i, threshold)]
    return widget("item", name, x, y, w, h, fields)


def graph(name, ref, x, y, w, h, datasets, period="now-1y", ymin=None, ymax=None):
    """datasets: list of dicts: items [(itemid, color)], type, stacked, fill, approximation.
    ymin / ymax: fixed range of the Y axis.
    All data sets use the right Y axis; the left Y axis is hidden.
    Legend in one column, one line per item."""
    lines = sum(len(ds["items"]) for ds in datasets)
    fields = [fs("reference", ref), fs("time_period.from", period), fs("time_period.to", "now"),
              fi("legend_lines", lines), fi("legend_columns", 1), fi("lefty", 0), fi("righty", 1)]
    if ymin is not None:
        fields.append(fs("righty_min", str(ymin)))
    if ymax is not None:
        fields.append(fs("righty_max", str(ymax)))
    for n, ds in enumerate(datasets):
        fields.append(fi("ds.%d.dataset_type" % n, 0))
        for m, (itemid, color) in enumerate(ds["items"]):
            fields += [fitem("ds.%d.itemids.%d" % (n, m), itemid), fs("ds.%d.color.%d" % (n, m), color)]
        for opt in ("type", "stacked", "fill"):
            if ds.get(opt):
                fields.append(fi("ds.%d.%s" % (n, opt), ds[opt]))
        fields.append(fi("ds.%d.axisy" % n, 1))
        fields.append(fi("ds.%d.missingdatafunc" % n, 3))
        # Max instead of average: whole numbers for counts (no 16.3333 from averaged trends).
        # Stacked: average - the max of each item comes from different moments and the stack would exceed the total
        fields.append(fi("ds.%d.approximation" % n, ds.get("approximation", 2 if ds.get("stacked") else 4)))
    return widget("svggraph", name, x, y, w, h, fields)


def gauge(name, itemid, x, y, w, h, decimals=1):
    # 0..100 %, value + units + arc (green value, red empty part)
    fields = [fitem("itemid.0", itemid), fs("min", 0), fs("max", 100),
              fi("show.0", 2), fi("show.1", 3), fi("show.2", 5), fi("decimal_places", decimals),
              fi("value_size", 30), fi("value_arc_size", 30), fs("value_arc_color", "4CAF50"),
              fs("empty_color", "E65660"), fi("units_size", 20)]
    return widget("gauge", name, x, y, w, h, fields)


def pie(name, x, y, w, h, items, legend_lines=2, value_bold=False, legend_columns=1, total_show=True, legend_value=False):
    """total_show: the total in the middle; legend_value: the values in the legend."""
    fields = [fi("ds.0.dataset_type", 0)]
    for m, (itemid, color) in enumerate(items):
        fields += [fitem("ds.0.itemids.%d" % m, itemid), fs("ds.0.color.%d" % m, color),
                   fi("ds.0.type.%d" % m, 0)]
    fields += [fi("draw_type", 1), fi("width", 40), fi("stroke", 7), fi("space", 7),
               fi("decimal_places", 0), fs("time_period.from", "now-1d"), fs("time_period.to", "now"),
               fi("legend_columns", legend_columns), fi("legend_lines", legend_lines)]
    if total_show:
        fields.append(fi("total_show", 1))
    if legend_value:
        fields.append(fi("legend_value", 1))
    if value_bold:
        fields.append(fi("value_bold", 1))
    return widget("piechart", name, x, y, w, h, fields)


def pie_pattern(name, x, y, w, h, host, datasets, legend_lines=10):
    """Pie chart of the items of the host whose names match the patterns, a color per data set
    (values in the legend, no total)."""
    fields = []
    for n, (patterns, color) in enumerate(datasets):
        fields += [fi("ds.%d.dataset_type" % n, 1), fs("ds.%d.hosts.0" % n, host), fs("ds.%d.color" % n, color)]
        fields += [fs("ds.%d.items.%d" % (n, m), pat) for m, pat in enumerate(patterns)]
    fields += [fi("draw_type", 1), fi("width", 40), fi("stroke", 7), fi("space", 7),
              fi("decimal_places", 0), fs("time_period.from", "now-1d"), fs("time_period.to", "now"),
              fi("legend_columns", 1), fi("legend_lines", legend_lines), fi("legend_value", 1)]
    return widget("piechart", name, x, y, w, h, fields)


def group_fields(prefix, groupids):
    return [fgroup("%s.%d" % (prefix, i), g) for i, g in enumerate(groupids)]


def top_hosts(name, ref, x, y, w, h, groupids, columns, order_column, order=2, lines=500):
    """columns: list of dicts: name, item (item name) or data=2 (host name), text, thresholds, last, ...

    last: time period (for example now-90d) - the last value in it (aggregation "last"). Dashboards show the
    last value only from the last 24 hours (Max history display period), the install runs come once per
    maintenance window.
    """
    fields = [fs("reference", ref), fi("column", order_column), fi("order", order), fi("show_lines", lines)]
    fields += group_fields("groupids", groupids)
    for n, c in enumerate(columns):
        p = "columns.%d." % n
        fields += [fs(p + "name", c["name"]), fs(p + "base_color", c.get("color", ""))]
        if c.get("host"):
            fields.append(fi(p + "data", 2))
            continue
        fields += [fi(p + "data", 1), fs(p + "item", c["item"])]
        if c.get("text"):
            fields.append(fi(p + "display_value_as", 1))
        else:
            fields.append(fi(p + "decimal_places", c.get("decimals", 0)))
        if c.get("last"):
            fields += [fi(p + "aggregate_function", 7), fs(p + "time_period.from", c["last"]), fs(p + "time_period.to", "now")]
        for m, (threshold, color) in enumerate(c.get("thresholds", ())):
            fields += [fs("columnsthresholds.%d.color.%d" % (n, m), color),
                       fs("columnsthresholds.%d.threshold.%d" % (n, m), threshold)]
    return widget("tophosts", name, x, y, w, h, fields)


def honeycomb(name, ref, x, y, w, h, groupids, item_name, thresholds):
    fields = [fs("reference", ref), fs("items.0", item_name), fi("show.0", 1), fi("show.1", 2),
              fs("primary_label", "{HOST.NAME}"), fi("secondary_label_decimal_places", 0)]
    fields += group_fields("groupids", groupids)
    for i, (threshold, color) in enumerate(thresholds):
        fields += [fs("thresholds.%d.color" % i, color), fs("thresholds.%d.threshold" % i, threshold)]
    return widget("honeycomb", name, x, y, w, h, fields)


def scatter(name, ref, x, y, w, h, groupids, x_item, y_item, thresholds=(), period="now-1d", interval="1d"):
    """Scatter plot (Zabbix 8.0): one point per host - the last value of x_item (X) and y_item (Y) in the period.
    thresholds: [(x, y, color)] - a point with X >= x AND Y >= y gets the color (the highest threshold wins)."""
    fields = [fs("reference", ref), fi("ds.0.dataset_type", 1), fs("ds.0.hosts.0", "*"),
              fs("ds.0.x_axis_items.0", x_item), fs("ds.0.y_axis_items.0", y_item), fs("ds.0.color", BLUE),
              fi("ds.0.aggregate_function", 7), fs("ds.0.aggregate_interval", interval), fi("ds.0.marker_size", 1),
              fs("time_period.from", period), fs("time_period.to", "now"),
              fs("x_axis_min", 0), fs("y_axis_min", 0), fi("legend", 0)]
    fields += group_fields("ds.0.hostgroupids", groupids)
    for i, (tx, ty, color) in enumerate(thresholds):
        fields += [fs("thresholds.%d.color" % i, color), fs("thresholds.%d.x_axis_threshold" % i, tx),
                   fs("thresholds.%d.y_axis_threshold" % i, ty)]
    return widget("scatterplot", name, x, y, w, h, fields)


def problems(name, ref, x, y, w, h, groupids, show=3, problem=None):
    """show: 1 recent problems, 3 history; problem: filter by the problem name"""
    fields = [fs("reference", ref), fi("show", show), fi("show_tags", 3), fi("show_lines", 25),
              fs("tags.0.tag", TEMPLATE_PROBLEM_TAG[0]), fi("tags.0.operator", 1),
              fs("tags.0.value", TEMPLATE_PROBLEM_TAG[1])]
    if problem:
        fields.append(fs("problem", problem))
    fields += group_fields("groupids", groupids)
    return widget("problems", name, x, y, w, h, fields)


# Colors of "Patch - Automatic updates": 0 disabled (none), 1 OS security (yellow), 2 OS all (blue),
# 3 patch management (purple), 4 OS + patch management (orange - choose one), 5 Azure Update Manager (cyan),
# 6 Azure Update Manager + patch management (orange - choose one), 7 SCCM (brown), 8 SCCM + patch management (orange)
AUTO_THRESHOLDS = [("0", ""), ("1", YELLOW), ("2", BLUE), ("3", PURPLE), ("4", ORANGE), ("5", CYAN), ("6", ORANGE),
                   ("7", BROWN), ("8", ORANGE)]

# Pie chart "Automatic updates": summary item per value of patch.autoupdate (key, legend, color);
# the conflicts (two sources) in shades of orange / red
AUTO_SUMMARY = [
    ("patch.summary.autoupdate[0]", "Disabled", "9E9E9E"),
    ("patch.summary.autoupdate[1]", "OS security", YELLOW),
    ("patch.summary.autoupdate[2]", "OS all", BLUE),
    ("patch.summary.autoupdate[3]", "Patch management", PURPLE),
    ("patch.summary.autoupdate[4]", "OS + Patch management", ORANGE),
    ("patch.summary.autoupdate[5]", "Azure Update Manager", CYAN),
    ("patch.summary.autoupdate[6]", "Azure + Patch management", "E64A19"),
    ("patch.summary.autoupdate[7]", "SCCM", BROWN),
    ("patch.summary.autoupdate[8]", "SCCM + Patch management", RED),
]

# Columns of the host table (item names of the template 'PatchBix - Patch management all OS')
HOST_COLUMNS = [
    {"name": "Host", "host": True},
    {"name": "OS", "item": "Patch - OS name", "text": True},
    {"name": "All", "item": "Patch - Updates: All", "thresholds": [("1", ORANGE), ("10", RED)]},
    {"name": "Crit", "item": "Patch - Updates: Critical", "thresholds": [("1", RED)]},
    {"name": "Sec", "item": "Patch - Updates: Security", "thresholds": [("1", ORANGE)]},
    {"name": "Kernel", "item": "Patch - Updates: Kernel", "thresholds": [("1", YELLOW)]},
    {"name": "Def", "item": "Patch - Updates: Definition"},
    {"name": "Held", "item": "Patch - Updates: Held / hidden"},
    {"name": "Reboot", "item": "Patch - Reboot required", "thresholds": [("1", YELLOW)]},
    {"name": "Uptime", "item": "Patch - Time since last reboot", "thresholds": [("7776000", ORANGE)]},
    {"name": "Last update", "item": "Patch - Last update age", "thresholds": [("2592000", ORANGE), ("3888000", RED)]},
    # Auto: 0 disabled, 1 OS security only, 2 OS all updates, 3 patch management (maintenance window set), 4 OS + patch management,
    # 5 Azure Update Manager (Arc scheduled patching), 6 Azure + patch management, 7 SCCM, 8 SCCM + patch management
    {"name": "Auto", "item": "Patch - Automatic updates", "thresholds": AUTO_THRESHOLDS},
    # The exact setting: Windows Update policy / WSUS, unattended-upgrades, dnf-automatic, maintenance window
    {"name": "Auto detail", "item": "Patch - Automatic updates detail", "text": True},
    # Update source: Windows Update / WSUS <server> / apt, dnf, yum; availability 0 (down) brown, 1 no color
    {"name": "Update source", "item": "Patch - Update source", "text": True},
    {"name": "Source", "item": "Patch - Update source availability", "thresholds": [("0", BROWN), ("1", "")]},
    {"name": "Last check", "item": "Patch - Last check age", "thresholds": [("172800", RED)]},
    {"name": "Check", "item": "Patch - Check result", "text": True},
    # Version of the check script on the host (old scripts: empty or an older version)
    {"name": "Script", "item": "Patch - Check script version", "text": True},
    # Patch settings that are set: ✎ = host macro {$PATCH.CONF.*}, ▤ = patchbix.conf (the item preprocessing shows
    # [S] / [C] as the symbols); empty = nothing set (no automatic updates); maintenance window with the update types
    {"name": "Config (✎ macro, ▤ conf)", "item": "Patch - Config", "text": True},
    {"name": "Excluded", "item": "Patch - Excluded updates (config)", "text": True},
    {"name": "Excl. pending", "item": "Patch - Updates: Excluded", "thresholds": [("1", YELLOW)]},
    # Urgent update (host macro {$PATCH.CONF.UPDATE_PACKAGE}: packages on Linux, KB numbers on Windows), its reboot (right away / in the
    # maintenance window / never) and a reboot left for the maintenance window (start of the window, orange)
    {"name": "Urgent update", "item": "Patch - Urgent package update", "text": True},
    {"name": "Upd. reboot", "item": "Patch - Reboot after urgent update", "text": True},
    {"name": "Reboot sched.", "item": "Patch - Reboot scheduled (maintenance window)", "thresholds": [("1", ORANGE)]},
]

# Urgent package updates and the reboots left for the maintenance window (page Reboot and installs)
URGENT_COLUMNS = [
    {"name": "Host", "host": True},
    {"name": "Reboot scheduled", "item": "Patch - Reboot scheduled (maintenance window)", "thresholds": [("1", ORANGE)]},
    {"name": "Urgent update", "item": "Patch - Urgent package update", "text": True},
    {"name": "Reboot after it", "item": "Patch - Reboot after urgent update", "text": True},
    {"name": "Reboot", "item": "Patch - Reboot required", "thresholds": [("1", YELLOW)]},
    {"name": "Next window", "item": "Patch - Next maintenance window"},
    {"name": "Last install result", "item": "Patch install - Result", "text": True, "last": "now-90d"},
]


# Install runs (patch.install.*) come once per maintenance window: the last value in this period
INSTALL_PERIOD = "now-90d"


def build_pages(ids, groupids, summary_host, scatter_plot=True):
    """summary_host: the host with the discovered items of the pattern pie charts (PATTERN_PIES)."""
    i = ids
    (os_name, os_ds), (win_name, win_ds), (scr_name, scr_ds) = PATTERN_PIES
    # Legend in one column, 10 lines
    os_pie = pie_pattern(os_name, 0, 6, 18, 7, summary_host, os_ds)
    overview = [
        tile("Hosts", i["patch.summary.hosts"], 0, 0, 9, 3),
        gauge("Compliance", i["patch.summary.compliance"], 9, 0, 9, 3),
        tile("With pending updates", i["patch.summary.hosts.updates"], 18, 0, 9, 3, [("0", GREEN), ("1", ORANGE)]),
        tile("With security updates", i["patch.summary.hosts.security"], 27, 0, 9, 3, [("0", GREEN), ("1", ORANGE)]),
        tile("With critical updates", i["patch.summary.hosts.critical"], 36, 0, 9, 3, [("0", GREEN), ("1", RED)]),
        tile("Reboot required", i["patch.summary.hosts.reboot"], 45, 0, 9, 3, [("0", GREEN), ("1", YELLOW)]),
        tile("Failed installs", i["patch.summary.hosts.installfailed"], 54, 0, 9, 3, [("0", GREEN), ("1", RED)]),
        tile("No data", i["patch.summary.hosts.nodata"], 63, 0, 9, 3, [("0", GREEN), ("1", RED)]),

        tile("Pending updates", i["patch.summary.updates.all"], 0, 3, 9, 3),
        tile("Pending security updates", i["patch.summary.updates.security"], 9, 3, 9, 3, [("1", ORANGE)]),
        tile("Pending critical updates", i["patch.summary.updates.critical"], 18, 3, 9, 3, [("1", RED)]),
        tile("Not updated for 45+ days", i["patch.summary.hosts.outdated"], 27, 3, 9, 3, [("0", GREEN), ("1", ORANGE)]),
        tile("Automatic updates off", i["patch.summary.hosts.autoupdate.off"], 36, 3, 9, 3),
        tile("Update source down", i["patch.summary.hosts.source.down"], 45, 3, 9, 3, [("0", GREEN), ("1", RED)]),
        tile("Average uptime", i["patch.summary.uptime.avg"], 54, 3, 9, 3, value_size=20),
        tile("Average time since update", i["patch.summary.lastupdate.avg"], 63, 3, 9, 3, value_size=20),

        os_pie,
        pie("Update compliance", 18, 6, 18, 7, [(i["patch.summary.hosts.uptodate"], GREEN),
                                                (i["patch.summary.hosts.updates"], RED)],
            legend_lines=3, value_bold=True),
        pie("Automatic updates", 36, 6, 18, 7, [(i[key], color) for key, _, color in AUTO_SUMMARY], legend_lines=10,
            total_show=False, legend_value=True),
        # Config: how many hosts have which maintenance window (macro or patchbix.conf)
        pie_pattern(win_name, 54, 6, 18, 7, summary_host, win_ds),

        graph("Hosts without (green) / with (red) pending updates (1 year)", "PMHWU", 0, 13, 36, 6, [
            {"items": [(i["patch.summary.hosts.uptodate"], GREEN), (i["patch.summary.hosts.updates"], RED)],
             "stacked": 1, "fill": 7}]),
        graph("Pending updates - all / security / critical (1 year)", "PMPUA", 36, 13, 36, 6, [
            {"items": [(i["patch.summary.updates.all"], BLUE), (i["patch.summary.updates.security"], ORANGE),
                       (i["patch.summary.updates.critical"], RED)], "fill": 2}]),
        honeycomb("Hosts by pending security updates", "PMHCB", 0, 19, 54, 7, groupids,
                  "Patch - Updates: Security", [("0", GREEN), ("1", ORANGE), ("10", RED), ("20", DARKRED)]),
        pie_pattern(scr_name, 54, 19, 18, 7, summary_host, scr_ds),
        # Compliance %: average (a percentage, decimals are fine), Y axis 0-100
        graph("Compliance - hosts without security updates (1 year)", "PMCPA", 0, 26, 24, 5, [
            {"items": [(i["patch.summary.compliance"], GREEN)], "fill": 3, "approximation": 2}], ymin=0, ymax=100),
        graph("Hosts with reboot required (1 year)", "PMRBA", 24, 26, 24, 5, [
            {"items": [(i["patch.summary.hosts.reboot"], YELLOW)], "type": 3}]),
        graph("Average uptime / time since update (1 year)", "PMUPA", 48, 26, 24, 5, [
            {"items": [(i["patch.summary.uptime.avg"], CYAN), (i["patch.summary.lastupdate.avg"], ORANGE)], "fill": 3}]),

    ]
    if scatter_plot:
        # Which hosts to patch first: top right = long without an update AND many pending updates (Zabbix 8.0)
        overview.append(scatter(
            "Hosts: time since last update (X) vs pending updates (Y) - top right first (orange > 30 d and >= 1, red > 45 d and >= 10)",
            "PMSCA", 0, 31, 72, 9, groupids, "Patch - Last update age", "Patch - Updates: All",
            [("2592000", "1", ORANGE), ("3888000", "10", RED)]))
    overview.append(problems("Patch management problems", "PMPRA", 0, 40 if scatter_plot else 31, 72, 8, groupids))
    hosts = [
        top_hosts("All hosts - pending updates", "PMTHA", 0, 0, 72, 40, groupids, HOST_COLUMNS, order_column=2),
    ]
    reboot = [
        top_hosts("Longest uptime (reboot needed / missing patches)", "PMTHB", 0, 0, 36, 20, groupids, [
            {"name": "Host", "host": True},
            {"name": "Uptime", "item": "Patch - Time since last reboot", "thresholds": [("7776000", ORANGE)]},
            {"name": "Reboot", "item": "Patch - Reboot required", "thresholds": [("1", YELLOW)]},
            {"name": "Reason", "item": "Patch - Reboot reason", "text": True},
        ], order_column=1, lines=50),
        top_hosts("Longest without installed updates", "PMTHC", 36, 0, 36, 20, groupids, [
            {"name": "Host", "host": True},
            {"name": "Last update", "item": "Patch - Last update age", "thresholds": [("2592000", ORANGE), ("3888000", RED)]},
            {"name": "Pending", "item": "Patch - Updates: All", "thresholds": [("1", ORANGE)]},
            {"name": "Next window", "item": "Patch - Next maintenance window"},
        ], order_column=1, lines=50),
        top_hosts("Last install runs", "PMTHD", 0, 20, 72, 20, groupids, [
            {"name": "Host", "host": True},
            {"name": "Status", "item": "Patch install - Status", "thresholds": [("1", RED)], "last": INSTALL_PERIOD},
            {"name": "Installed", "item": "Patch install - Installed count", "last": INSTALL_PERIOD},
            {"name": "Failed", "item": "Patch install - Failed count", "thresholds": [("1", RED)], "last": INSTALL_PERIOD},
            {"name": "Last run", "item": "Patch install - Last run age", "last": INSTALL_PERIOD},
            {"name": "Result", "item": "Patch install - Result", "text": True, "last": INSTALL_PERIOD},
        ], order_column=1, lines=200),
        # Urgent update ({$PATCH.CONF.UPDATE_PACKAGE}: packages on Linux, KB numbers on Windows) and the reboots
        # left for the maintenance window ({$PATCH.CONF.UPDATE_REBOOT} false) - scheduled first
        top_hosts("Urgent package update and reboots scheduled for the maintenance window", "PMTHE", 0, 40, 72, 12,
                  groupids, URGENT_COLUMNS, order_column=1, lines=100),
    ]
    # Last run: the install job of PatchBix / Ansible (with its output), only hosts with an install run;
    # Last update installed: the newest install in the update history of the host, whoever installed it
    # (Azure, OS automatic updates, ...) - the second table shows all hosts by it
    last_updated = [
        top_hosts("Last install runs (newest first) - result and installed updates", "PMLUA", 0, 0, 72, 28, groupids, [
            {"name": "Host", "host": True},
            {"name": "Last run", "item": "Patch install - Last run time", "last": INSTALL_PERIOD},
            {"name": "Status", "item": "Patch install - Status", "thresholds": [("1", RED)], "last": INSTALL_PERIOD},
            {"name": "Installed", "item": "Patch install - Installed count", "last": INSTALL_PERIOD},
            {"name": "Failed", "item": "Patch install - Failed count", "thresholds": [("1", RED)], "last": INSTALL_PERIOD},
            {"name": "Result", "item": "Patch install - Result", "text": True, "last": INSTALL_PERIOD},
            {"name": "Installed updates", "item": "Patch install - Installed updates", "text": True, "last": INSTALL_PERIOD},
            {"name": "Reboot", "item": "Patch - Reboot required", "thresholds": [("1", YELLOW)]},
            {"name": "Last update installed", "item": "Patch - Last update installed"},
            {"name": "Update history (on the host)", "item": "Patch - Update history", "text": True},
        ], order_column=1, lines=200),
        problems("Failed install runs", "PMPRB", 0, 28, 72, 10, groupids, show=1, problem="install run failed"),
        top_hosts("All hosts - last update installed on the host (any source: PatchBix, Azure Update Manager, OS, manual), newest first",
                  "PMLUB", 0, 38, 72, 20, groupids, [
            {"name": "Host", "host": True},
            {"name": "Last update installed", "item": "Patch - Last update installed"},
            {"name": "Pending", "item": "Patch - Updates: All"},
            {"name": "Automatic updates", "item": "Patch - Automatic updates detail", "text": True},
            {"name": "Update history (on the host)", "item": "Patch - Update history", "text": True},
        ], order_column=1, lines=200),
    ]
    # The patch settings (maintenance window, auto update, excluded) are columns of the Hosts table
    return [
        {"name": "Overview", "widgets": overview},
        {"name": "Hosts", "widgets": hosts},
        {"name": "Reboot and installs", "widgets": reboot},
        {"name": "Last updated", "widgets": last_updated},
    ]


def link_summary_template(api, hostid, args):
    """Template 'PatchBix - Patch management summary' on the summary host, with the API URL (and token) macros."""
    tpl = api.call("template.get", {"filter": {"host": [SUMMARY_TEMPLATE]}, "output": ["templateid"]})
    if not tpl:
        sys.exit("Template '%s' not found - import template_patchbix_summary_<version>.yaml (dashboard folder) first" % SUMMARY_TEMPLATE)
    host = api.call("host.get", {"hostids": hostid, "output": ["hostid"], "selectParentTemplates": ["templateid"],
                                 "selectMacros": ["hostmacroid", "macro", "value", "type"]})[0]
    if tpl[0]["templateid"] not in {t["templateid"] for t in host["parentTemplates"]}:
        print("Linking template '%s' to the summary host" % SUMMARY_TEMPLATE)
        api.call("host.massadd", {"hosts": [{"hostid": hostid}], "templates": [{"templateid": tpl[0]["templateid"]}]})
    macros = {m["macro"]: m for m in host["macros"]}
    url = args.api_url or args.url.rstrip("/") + ("" if args.url.rstrip("/").endswith("api_jsonrpc.php") else "/api_jsonrpc.php")
    wanted = [("{$PATCH.API.URL}", url, 0, args.api_url or "{$PATCH.API.URL}" not in macros)]
    if args.api_token:
        wanted.append(("{$PATCH.API.TOKEN}", args.api_token, 1, True))
    for macro, value, mtype, force in wanted:
        if not force:
            continue
        if macro in macros:
            api.call("usermacro.update", {"hostmacroid": macros[macro]["hostmacroid"], "value": value, "type": mtype})
        else:
            api.call("usermacro.create", {"hostid": hostid, "macro": macro, "value": value, "type": mtype})
        print("Summary host macro %s set" % macro)
    if "{$PATCH.API.TOKEN}" not in macros and not args.api_token:
        print("WARNING: set the host macro {$PATCH.API.TOKEN} of '%s' (secret) to an API token of a read-only user"
              " (or run with --api-token) - without it the OS / window / script version pie charts stay empty" % args.summary_host)
    # Read the values now (the API item runs every 30 min)
    api_item = api.call("item.get", {"hostids": hostid, "filter": {"key_": "patch.lld.api"}, "output": ["itemid"]})
    if api_item:
        try:
            api.call("task.create", [{"type": 6, "request": {"itemid": api_item[0]["itemid"]}}])
        except RuntimeError:
            pass


API_ROLE = "PatchBix API read-only"
API_USERGROUP = "PatchBix API"
API_TOKEN_NAME = "PatchBix summary"


def random_password(length=40):
    """Random password that meets any Zabbix password policy (lower, upper, digit, special). Nobody needs it:
    the user only logs in with its API token, the frontend access of its group is disabled."""
    import secrets
    import string
    sets = [string.ascii_lowercase, string.ascii_uppercase, string.digits, "!#%+-.:=?@_"]
    chars = [secrets.choice(s) for s in sets] + [secrets.choice("".join(sets)) for _ in range(length - len(sets))]
    secrets.SystemRandom().shuffle(chars)
    return "".join(chars)


def ensure_api_user(api, args, hostid):
    """Read-only API user for the summary template ({$PATCH.API.TOKEN}), created with the token of a Super admin:
    role of type Super admin with only the API method item.get and no UI (reads the items of all hosts, also in
    host groups added later), user group without frontend access, user, API token.
    Returns a new token, or "" when the summary host already has the macro (--renew-api-token generates a new one)."""
    # Role of type Super admin: sees all hosts, whatever host groups are added later (no host group permissions
    # to maintain), but the API allows only item.get and there is no access to the UI, modules or actions - the
    # token can only read items.
    rules = {"ui.default_access": 0, "modules.default_access": 0, "actions.default_access": 0,
             "api.access": 1, "api.mode": 1, "api": ["item.get"]}
    roles = api.call("role.get", {"filter": {"name": [API_ROLE]}, "output": ["roleid", "type"]})
    if roles:
        roleid = roles[0]["roleid"]
        if roles[0]["type"] != "3":
            print("User role '%s': type Super admin (sees all hosts), API item.get only" % API_ROLE)
            api.call("role.update", {"roleid": roleid, "type": 3, "rules": rules})
    else:
        print("Creating user role '%s' (type Super admin - sees all hosts, API: item.get only, no UI)" % API_ROLE)
        roleid = api.call("role.create", {"name": API_ROLE, "type": 3, "rules": rules})["roleids"][0]

    # User group: no frontend access (no host group permissions needed with the Super admin type)
    ugroups = api.call("usergroup.get", {"filter": {"name": [API_USERGROUP]}, "output": ["usrgrpid"]})
    if ugroups:
        ugid = ugroups[0]["usrgrpid"]
    else:
        print("Creating user group '%s' (no frontend access)" % API_USERGROUP)
        ugid = api.call("usergroup.create", {"name": API_USERGROUP, "gui_access": 3})["usrgrpids"][0]

    # User
    users = api.call("user.get", {"filter": {"username": [args.api_user]}, "output": ["userid"]})
    if users:
        userid = users[0]["userid"]
    else:
        print("Creating user '%s'" % args.api_user)
        userid = api.call("user.create", {
            "username": args.api_user, "name": "PatchBix", "surname": "API", "passwd": random_password(),
            "roleid": roleid, "usrgrps": [{"usrgrpid": ugid}]})["userids"][0]

    # Token: only when the summary host has no token macro yet (or --renew-api-token)
    macros = api.call("usermacro.get", {"hostids": hostid, "filter": {"macro": ["{$PATCH.API.TOKEN}"]},
                                        "output": ["hostmacroid"]})
    if macros and not args.renew_api_token:
        print("API user '%s' ready, the summary host already has {$PATCH.API.TOKEN} (--renew-api-token for a new one)"
              % args.api_user)
        return ""
    tokens = api.call("token.get", {"userids": userid, "filter": {"name": [API_TOKEN_NAME]}, "output": ["tokenid"]})
    if tokens:
        tokenid = tokens[0]["tokenid"]
    else:
        tokenid = api.call("token.create", {
            "name": API_TOKEN_NAME, "userid": userid,
            "description": "Read-only token of the summary template (created by patchbix_dashboard.py)"})["tokenids"][0]
    token = api.call("token.generate", [tokenid])[0]["token"]
    print("API token '%s' of '%s' generated, stored in {$PATCH.API.TOKEN} of the summary host" % (API_TOKEN_NAME, args.api_user))
    return token


# --------------------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description="Create / update the Zabbix patch management dashboard.")
    ap.add_argument("--url", default=os.environ.get("ZABBIX_URL"))
    ap.add_argument("--token", default=os.environ.get("ZABBIX_TOKEN"))
    ap.add_argument("--group", action="append", default=[], help="host group filter (repeatable)")
    ap.add_argument("--name", default="PatchBix")
    ap.add_argument("--summary-host", default="PatchBix summary")
    ap.add_argument("--summary-group", default="PatchBix")
    ap.add_argument("--nodata", type=int, default=172800)
    ap.add_argument("--maxage", type=int, default=3888000)
    ap.add_argument("--api-url", default="",
                    help="frontend API URL as the Zabbix server sees it, for the summary template (default: --url)")
    ap.add_argument("--api-token", default="",
                    help="API token of a read-only user for the summary template (stored as a secret host macro)")
    ap.add_argument("--create-api-user", action="store_true",
                    help="create the read-only API user and its token for the summary template "
                         "(needs the token of a Super admin)")
    ap.add_argument("--api-user", default="patchbix-api", help="name of the read-only API user (default: patchbix-api)")
    ap.add_argument("--renew-api-token", action="store_true",
                    help="with --create-api-user: generate a new token also when the summary host has one")
    ap.add_argument("--also-page", action="append", default=[], metavar="DASHBOARD/PAGE",
                    help="also copy the Overview widgets to this page of another dashboard (repeatable), "
                         "e.g. 'Global view/Patch management'")
    ap.add_argument("--insecure", action="store_true")
    args = ap.parse_args()
    if not args.url or not args.token:
        ap.error("set --url / --token or the environment variables ZABBIX_URL / ZABBIX_TOKEN")

    api = ZabbixAPI(args.url, args.token, args.insecure)

    # Zabbix version: the scatter plot widget exists from Zabbix 8.0 (apiinfo.version is called without the token)
    version = api.call("apiinfo.version", {}, auth=False)
    major = tuple(int(x) for x in version.split(".")[:2])
    if major < (7, 4):
        sys.exit("Zabbix %s: the dashboard needs Zabbix 7.4 or newer" % version)
    print("Zabbix %s" % version)
    for tpl_name, tpl_file in (("PatchBix - Patch management all OS", "template_patchbix_%s.yaml"),
                               (SUMMARY_TEMPLATE, "dashboard/template_patchbix_summary_%s.yaml")):
        if not api.call("template.get", {"filter": {"host": [tpl_name]}, "output": ["templateid"]}):
            sys.exit("Template '%s' not found - import %s first"
                     % (tpl_name, tpl_file % ("8.0" if major >= (8, 0) else "7.4")))

    groupids = []
    for g in args.group:
        found = api.call("hostgroup.get", {"filter": {"name": [g]}, "output": ["groupid"]})
        if not found:
            sys.exit("Host group not found: %s" % g)
        groupids.append(found[0]["groupid"])
    flt = ""
    if args.group:
        flt = "?[" + " or ".join('group="%s"' % g.replace('"', '\\"') for g in args.group) + "]"

    summary_group = ensure_group(api, args.summary_group)
    hostid = ensure_summary_host(api, args.summary_host, summary_group)
    auto_defs = [(key, label, 'count(last_foreach(/*/patch.autoupdate%s),"eq",%s)' % (flt, key.split("[")[1].rstrip("]")), 3, "")
                 for key, label, _ in AUTO_SUMMARY]
    ids = ensure_items(api, hostid, summary_items(flt, args.nodata, args.maxage) + auto_defs)
    if args.create_api_user and not args.api_token:
        args.api_token = ensure_api_user(api, args, hostid)
    link_summary_template(api, hostid, args)

    pages = build_pages(ids, groupids, args.summary_host, scatter_plot=major >= (8, 0))
    existing = api.call("dashboard.get", {"filter": {"name": [args.name]}, "output": ["dashboardid"]})
    if existing:
        api.call("dashboard.update", {"dashboardid": existing[0]["dashboardid"], "pages": pages})
        dashboardid = existing[0]["dashboardid"]
        print("Dashboard updated: %s" % args.name)
    else:
        dashboardid = api.call("dashboard.create", {
            "name": args.name, "private": 0, "display_period": 60, "auto_start": 0, "pages": pages,
        })["dashboardids"][0]
        print("Dashboard created: %s" % args.name)
    print("%s/zabbix.php?action=dashboard.view&dashboardid=%s" % (args.url.rstrip("/"), dashboardid))
    for spec in args.also_page:
        sync_page(api, spec, pages[0]["widgets"])
    print("Summary items need a few minutes (5m interval) before the tiles show values.")


def sync_page(api, spec, widgets):
    """Copy the Overview widgets to a page of another dashboard ("<dashboard>/<page>"), e.g. a page of Global view
    (the other pages of that dashboard are not changed). The widget references get the prefix G - a reference
    must be unique in a dashboard."""
    dash_name, _, page_name = spec.rpartition("/")
    found = api.call("dashboard.get", {"filter": {"name": [dash_name]}, "output": ["dashboardid"], "selectPages": "extend"})
    if not found:
        print("WARNING: dashboard '%s' not found - page not synchronized" % dash_name)
        return
    dash = found[0]
    if page_name not in [p["name"] for p in dash["pages"]]:
        print("WARNING: page '%s' not found in '%s' - not synchronized" % (page_name, dash_name))
        return
    copy = []
    for w in widgets:
        fields = [dict(f, value="G" + f["value"][1:]) if f["name"] == "reference" else dict(f) for f in w["fields"]]
        copy.append(dict(w, fields=fields))
    pages = []
    for p in dash["pages"]:
        page = {"dashboard_pageid": p["dashboard_pageid"], "name": p["name"], "display_period": p["display_period"]}
        if p["name"] == page_name:
            page["widgets"] = copy
        else:
            page["widgets"] = [{k: w[k] for k in ("widgetid", "type", "name", "x", "y", "width", "height", "view_mode", "fields")}
                               for w in p["widgets"]]
        pages.append(page)
    api.call("dashboard.update", {"dashboardid": dash["dashboardid"], "pages": pages})
    print("Page '%s' of dashboard '%s' synchronized with the Overview" % (page_name, dash_name))


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as e:
        sys.exit("Zabbix API error: %s" % e)
