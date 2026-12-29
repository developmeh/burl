# The same lines as probe.c, from burl-mount's structs and constants.
require "../src/burl_mount/wire"

def layout(type : T.class) forall T
  name = T.name.split("::").last
  puts "#{name} #{sizeof(T)}"
  {% for field in T.instance_vars %}
    puts "#{name}.{{ field.name }} #{offsetof(T, @{{ field.name }})}"
  {% end %}
end

{% for name in %w[InHeader OutHeader InitIn InitOut Attr EntryOut AttrOut GetattrIn
                 OpenIn OpenOut ReadIn ReleaseIn ForgetIn BatchForgetIn ForgetOne
                 Dirent StatfsOut WriteIn WriteOut SetattrIn FlushIn FsyncIn
                 CreateIn RenameIn Rename2In] %}
  layout(Burl::Mount::Wire::{{ name.id }})
{% end %}

{% for name in Burl::Mount::Op.constants %}
  puts "{{ name }} #{Burl::Mount::Op::{{ name }}}"
{% end %}
{% for name in %w[MAJOR ROOT_NODE OPEN_KEEP_CACHE OPEN_DIRECT_IO ATOMIC_O_TRUNC
                 FATTR_SIZE FATTR_FH GETATTR_FH DT_DIR DT_REG] %}
  puts "{{ name.id }} #{Burl::Mount::{{ name.id }}}"
{% end %}
