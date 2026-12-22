# Prints the files of the jobs a program holds: nothing here is a request.
record JobParams, body : String
record Job, params : JobParams

ROOT = "/srv/jobs"
JOBS = [Job.new(JobParams.new("first.txt")), Job.new(JobParams.new("second.txt"))]

JOBS.each do |job|
  puts File.read(File.join(ROOT, job.params.body))
end
