// Same-origin proxy for the public Uptime Kuma status page.
// Kuma's API does not send CORS headers, so the browser cannot call
// status.sreeramkr.com directly from sreeramkr.com. This Pages Function runs
// only on /api/status (see _routes.json), combines the status page and
// heartbeat responses, and returns one small JSON object for the live pills.
const STATUS_ORIGIN = "https://status.sreeramkr.com";
const STATUS_SLUG = "main";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname !== "/api/status") {
      return env.ASSETS.fetch(request);
    }

    try {
      const [pageRes, heartbeatRes] = await Promise.all([
        fetch(STATUS_ORIGIN + "/api/status-page/" + STATUS_SLUG, { headers: { accept: "application/json" } }),
        fetch(STATUS_ORIGIN + "/api/status-page/heartbeat/" + STATUS_SLUG, { headers: { accept: "application/json" } }),
      ]);
      if (!pageRes.ok || !heartbeatRes.ok) {
        throw new Error("upstream " + pageRes.status + "/" + heartbeatRes.status);
      }

      const page = await pageRes.json();
      const heartbeat = await heartbeatRes.json();
      const monitors = [];
      for (const group of page.publicGroupList || []) {
        for (const monitor of group.monitorList || []) {
          const beats = (heartbeat.heartbeatList && heartbeat.heartbeatList[monitor.id]) || [];
          const last = beats[beats.length - 1] || null;
          monitors.push({
            id: monitor.id,
            name: monitor.name,
            // Uptime Kuma: 0 down, 1 up, 2 pending, 3 maintenance.
            status: last ? last.status : 2,
            ping: last ? last.ping : null,
            time: last ? last.time : null,
          });
        }
      }

      const down = monitors.some((m) => m.status === 0);
      const pending = monitors.some((m) => m.status === 2);
      const maintenance = (page.maintenanceList || []).length > 0;
      const overall = down ? "down" : pending ? "pending" : maintenance ? "maintenance" : "up";

      return Response.json(
        { overall: overall, monitors: monitors, checkedAt: new Date().toISOString() },
        { headers: { "Cache-Control": "public, max-age=30, s-maxage=30" } }
      );
    } catch (err) {
      return Response.json(
        { overall: "unknown", monitors: [] },
        { status: 502, headers: { "Cache-Control": "no-store" } }
      );
    }
  },
};
