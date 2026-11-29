attach 'an.db' as a; attach 'file:copy.burl?mode=ro' as c;
create temp table vh as select v.oid, v.kind, v.n, v.k, v.prev, o.hash, substr(o.body,1,instr(o.body,',')) tag from a.ver v join c.objects o on o.rowid=v.oid;
create index temp.vh_h on vh(hash); create index temp.vh_o on vh(oid);
create temp table rowsper as select h.oid, h.kind, h.n, h.k,
  (select count(*) from object_edges e where e.parent_hash=h.hash) oe,
  (select count(*) from edge_copies x where x.parent_hash=h.hash) ec from vh h;
select 'roots: versions, full rows, stored rows at N=128, of which deltas', count(*), sum(n), sum(oe+ec), sum(case when k%128<>0 then 1 end) from rowsper where kind='root';
select 'all: stored rows at N=128', sum(oe+ec) from rowsper;
select 'deltas whose object_edges count equals list length', count(*), sum(n), sum(oe+ec) from rowsper where k%128<>0 and oe=n;
select 'deltas whose base has another tag', count(*) from vh d join vh b on b.oid=d.prev where d.k%128<>0 and d.tag<>b.tag;
select 'tags in versions', tag, count(*) from vh group by tag;
