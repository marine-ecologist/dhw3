# Run inside crw/: Rscript history.R [maximum months].
source("update.R")
history_start <- as.Date("1985-03-25")
history_end <- as.Date("2025-12-31")
month_starts <- seq(as.Date("1985-03-01"), history_end, by="month")
month_end <- function(month) seq(month, by="month", length.out=2)[2]-1
history_path <- function(folder,month) paste0(daily_path(folder,month),".gz")

write_month <- function(month,folder,ids,w,cells,ix,total,fetch) {
  target <- history_path(folder,month)
  first <- max(month,history_start)
  last <- month_end(month)
  tmp <- tempfile("building-",tmpdir=folder,fileext=".csv.gz")
  on.exit(unlink(tmp))
  out <- gzfile(tmp,"wt",compression=6)
  tryCatch({
    writeLines(daily_header,out)
    day <- first
    while(day<=last) {
      v <- fetch(day,cells)
      if(is.null(v)||length(v)!=nrow(cells)) stop("Incomplete grid for ",day)
      records <- daily_records(day,v,ix,w,ids,total)
      write.table(records,out,sep=",",col.names=FALSE,row.names=FALSE)
      day <- day+1
    }
  },finally=close(out))
  # Verify round-trip, including the legacy literal ID "NA".
  tab <- read.csv(tmp,na.strings="",colClasses="character")
  dates <- seq(first,last,by="day")
  val <- as.numeric(ifelse(tab$dhw=="NA",NA_character_,tab$dhw))
  frac <- as.numeric(tab$valid_area_fraction)
  stopifnot(identical(names(tab),strsplit(daily_header,",",fixed=TRUE)[[1]]),
            identical(tab$date,rep(as.character(dates),each=length(ids))),
            identical(tab$ID,rep(ids,length(dates))),
            all(is.finite(frac) & frac>=0 & frac<=1),
            all(is.na(val) | (is.finite(val) & val>=0 & val<=100)),
            all(is.na(val)==(tab$dhw=="NA")))
  stopifnot(file.rename(tmp,target))
  data.frame(file=basename(target),start=as.character(first),end=as.character(last),
             rows=nrow(tab),missing=sum(is.na(val)),partial=sum(frac>0 & frac<1),
             md5=unname(tools::md5sum(target)))
}

backfill <- function(limit=1L,path="../data/CRW_DHWmax.csv",weights="weights.csv",
                     folder="daily",fetch=fetch_day) {
  stopifnot(length(limit)==1,is.finite(limit),limit>=1,limit==floor(limit))
  ids <- read.csv(path,na.strings="",colClasses="character")$ID
  w <- read.csv(weights,na.strings="",colClasses=c("character",rep("numeric",3)))
  stopifnot(length(ids)>0,!anyDuplicated(ids),setequal(w$ID,ids),all(w$m2>0))
  stamp <- unname(tools::md5sum(weights))
  cells <- unique(w[c("lon","lat")])
  key <- function(x) paste(x$lon,x$lat)
  ix <- match(key(w),key(cells))
  total <- reef_stats(rep(1,nrow(w)),w,ids)$area
  manifest <- file.path(folder,"history.csv")
  log <- if(file.exists(manifest)) read.csv(manifest,colClasses="character") else data.frame()
  if(nrow(log)) {
    files <- history_path(folder,month_starts[seq_len(nrow(log))])
    stopifnot(all(log$weights_md5==stamp), identical(log$file,basename(files)),
              all(file.exists(files)),all(as.numeric(log$rows)==
              (as.numeric(as.Date(log$end)-as.Date(log$start))+1)*length(ids)))
    if(!identical(unname(tools::md5sum(files)),log$md5)) stop("History checksum mismatch")
  }
  made <- 0L
  while(nrow(log)<length(month_starts) && made<limit) {
    month <- month_starts[nrow(log)+1L]
    message("Processing ",format(month,"%Y-%m"))
    if(!dir.exists(folder)) dir.create(folder,recursive=TRUE)
    entry <- write_month(month,folder,ids,w,cells,ix,total,fetch)
    entry$weights_md5 <- stamp
    log <- rbind(log,entry)
    tmp <- tempfile("index-",tmpdir=folder)
    write.csv(log,tmp,row.names=FALSE)
    stopifnot(file.rename(tmp,manifest))
    made <- made+1L
    message(nrow(log),"/",length(month_starts)," months complete through ",entry$end)
  }
  invisible(made)
}
if(sys.nframe()==0L) {
  args <- commandArgs(TRUE)
  backfill(if(length(args)) as.integer(args[1]) else 1L)
}
