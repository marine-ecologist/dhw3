# Run inside crw/: Rscript test.R. Synthetic data in a temporary folder; no downloads.
source("stats.R")
fails <- function(expr) inherits(try(expr,silent=TRUE),"try-error")
day <- as.Date
box <- tempfile("test-"); dir.create(box)
at <- function(...) file.path(box,...)

# The real weights must match the real archive.
real <- read.csv("../data/CRW_DHWmax.csv",na.strings="",colClasses="character")$ID
w <- read.csv("weights.csv",na.strings="",colClasses=c("character",rep("numeric",3)))
stopifnot(!anyDuplicated(real),setequal(w$ID,real),all(w$m2>0),!anyDuplicated(w[1:3]))

# NetCDF reading: right cells, right date, missing values kept.
lon <- 145+.05*(0:3); lat <- -16-.05*(0:2)
grid <- matrix(1:12,4,3); grid[4,3] <- NA
dims <- list(ncdim_def("lon","degrees_east",lon),ncdim_def("lat","degrees_north",lat),
             ncdim_def("time","seconds since 1981-01-01 00:00:00",
                       as.numeric(day("2026-01-05")-day("1981-01-01"))*86400+43200))
v <- ncvar_def("degree_heating_week","C-weeks",dims,-999)
nc <- nc_create(at("x.nc"),v); ncvar_put(nc,v,grid); nc_close(nc)
cells <- data.frame(lon=lon[c(2,4,4)],lat=lat[c(1,2,3)])
stopifnot(identical(as.numeric(read_grid(at("x.nc"),cells,day("2026-01-05"))),c(2,8,NA)),
          fails(read_grid(at("x.nc"),cells,day("2026-01-06"))))

# Three reefs, one of them with the literal ID "NA"; reef A spans two cells weighted 1:3.
archive <- c('"ID","Reef","lat","2024","2025"','"A","One",-16,1.5,2','"B","Two",-16,0.1,NA','"NA","U/N Reef",-16,3,4')
writeLines(archive,at("a.csv"))
write.csv(data.frame(ID=c("A","A","B","NA"),lon=lon,lat=-16,m2=c(1,3,2,2)),at("w.csv"),row.names=FALSE,quote=FALSE)
run <- function(end,fetch) update_crw(at("a.csv"),at("w.csv"),at("s.rds"),2026L,day(end),fetch,at("daily"))
field <- function(y) read.csv(at("a.csv"),check.names=FALSE,na.strings="")[[y]]
# Cell 1 peaks on 2 January and cell 2 on 3 January, so the annual value is 7, above any daily mean.
fake <- function(d,cells) c(if(d==day("2026-01-02")) 4 else 0,if(d==day("2026-01-03")) 8 else 0,1,2)
run("2026-01-02",fake); run("2026-01-03",fake)
stopifnot(identical(as.numeric(field("2026")),c(7,1,2)),
          identical(sub(",[^,]*$","",readLines(at("a.csv"))),archive),
          identical(readLines(at("a.csv.date")),"2026-01-03"),!run("2026-01-03",fake))
# A day NOAA has not posted yet stops quietly; an empty or damaged day fails and changes nothing.
before <- tools::md5sum(at("a.csv"))
stopifnot(!run("2026-01-04",function(d,cells) NULL),fails(run("2026-01-04",function(d,cells) rep(NA_real_,4))),
          identical(before,tools::md5sum(at("a.csv"))))
# New Year: 2026 is kept and 2027 starts again from zero.
run("2027-01-01",function(d,cells) if(format(d,"%Y")=="2027") rep(.5,4) else fake(d,cells))
stopifnot(identical(as.numeric(field("2026")),c(7,1,2)),identical(as.numeric(field("2027")),rep(.5,3)),
          nrow(read.csv(at("daily","CRW_DHW_2026-02.csv")))==28*3)

# History: partial first month, resume, whole calendar, then nothing left to do.
past <- function(n) backfill(n,at("a.csv"),at("w.csv"),at("past"),function(d,cells) c(1,1,1,NA))
suppressMessages(stopifnot(fails(past(1))))   # one reef in three missing is under the 95% limit
past <- function(n) backfill(n,at("a.csv"),at("w.csv"),at("past"),function(d,cells) rep(1,4))
suppressMessages({ stopifnot(past(1)==1,past(1000)==489,past(1)==0) })
log <- read.csv(at("past","history.csv"))
stopifnot(nrow(log)==490,sum(log$rows)==14892*3,log$start[1]=="1985-03-25",log$end[490]=="2025-12-31")
cat("changed",file=at("past",log$file[1]))
stopifnot(fails(past(1)))

# Daily statistics: reef A is a quarter in cell 1 and three quarters in cell 2.
writeLines(c("lon,lat,mmm",paste(lon,-16,c(29,30,28,27),sep=",")),at("mmm.csv"))
clean <- function(folder) backfill(1,at("a.csv"),at("w.csv"),at(folder),function(d,cells) c(2,6,1,0))
suppressMessages(clean("fresh"))
grids <- function(day,cells,product) switch(product,sst=c(30,31,28.5,NA),ssta=c(1,2,.5,NA),alert=c(4,2,1,NA))
stat <- function(fetch,out="stats") suppressMessages(add_stats(5,at("a.csv"),at("w.csv"),at("mmm.csv"),at("fresh"),at(out),fetch,2L))
stopifnot(stat(grids)==1,stat(grids)==0)
x <- read.csv(at("stats","CRW_1985-03.csv.xz"),na.strings="",colClasses=c(ID="character"))
stopifnot(nrow(x)==21,identical(names(x),stats_columns),identical(x$ID,rep(c("A","B","NA"),each=7)))
first <- function(id) unlist(x[x$ID==id,-(1:2)][1,])
stopifnot(identical(unname(first("A")),c("30.75","1.75","29.75","1","5","2","4","1")),
          identical(unname(first("B")),c("28.5","0.5","28","0.5","1","1","1","1")),
          identical(unname(first("NA")),c(rep("NA",4),"0",rep("NA",2),"1")))
# A failed download, or grids that disagree on coverage, must not leave a file behind.
stopifnot(fails(stat(function(day,cells,product) if(product=="ssta") stop("404") else grids(day,cells,product),"bad")),
          fails(stat(function(day,cells,product) if(product=="ssta") rep(1,4) else grids(day,cells,product),"bad")),
          !length(list.files(at("bad"),"^CRW_")))
unlink(box,recursive=TRUE)
message("All checks passed")
