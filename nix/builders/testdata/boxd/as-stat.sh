# stat-spec.sh runs `bash -e <this>` where it runs stat.sh: this hands the
# run to burl-boxd ($BURL_BOXD), under the same inputs (plan 1352, S2).
exec "$BURL_BOXD" stat
