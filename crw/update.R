# Run inside crw/: Rscript update.R. Dependencies: ncdf4 and curl CLI.
library(ncdf4)
read_grid <- function(file,cells,day,key=c("degree_heating_week","dhw","DHW"),low=0,high=100) {
  nc <- nc_open(file)
  on.exit(nc_close(nc))
  key <- intersect(key,names(nc$var))
  stopifnot(length(key)==1)
  dims <- nc$var[[key]]$dim
  nm <- vapply(dims,function(d)d$name,"")
  stopifnot(identical(nm,c("lon","lat","time")), dims[[3]]$len==1)
  time <- dims[[3]]
  unit <- sub(" .*","",time$units)
  origin <- as.Date(substr(sub(".*since ","",time$units),1,10))
  stopifnot(as.Date(origin+floor(time$vals/c(seconds=86400,hours=24,days=1)[unit]))==day)
  locate <- function(x,axis) {
    stopifnot(all(abs(abs(diff(axis))-.05)<.0001))
    k <- round((x-axis[1])/median(diff(axis)))+1
    stopifnot(all(k>=1 & k<=length(axis)),all(abs(axis[k]-x)<.0001))
    k
  }
  i <- locate(cells$lon,dims[[1]]$vals)
  j <- locate(cells$lat,dims[[2]]$vals)
  z <- ncvar_get(nc,key,start=c(min(i),min(j),1),
    count=c(diff(range(i))+1,diff(range(j))+1,1),collapse_degen=FALSE)
  v <- z[cbind(i-min(i)+1,j-min(j)+1,1)]
  stopifnot(any(is.finite(v)),all(is.na(v) | (v>=low & v<=high)))
  v
}
fetch_day <- function(day,cells) {
  url <- format(day,"https://www.star.nesdis.noaa.gov/pub/sod/mecb/crw/data/5km/v3.1_op/nc/v1.0/daily/dhw/%Y/ct5km_dhw_v3.1_%Y%m%d.nc")
  file <- tempfile(fileext=".nc")
  on.exit(unlink(file))
  code <- system2("curl",c("-sSL","--retry","3","--max-time","120","-w","%{http_code}","-o",shQuote(file),url),stdout=TRUE)
  if(identical(code,"404") && day>=as.Date(Sys.time(),tz="UTC")-3) return(NULL)
  if(!identical(code,"200")) stop("Download failed: ",url," ",code)
  read_grid(file,cells,day)
}
reef_stats <- function(values,w,ids) {
  ok <- is.finite(values)
  sums <- rowsum(cbind(weighted=values[ok]*w$m2[ok],area=w$m2[ok]),w$ID[ok])
  m <- match(ids,rownames(sums))
  area <- sums[m,2]
  area[is.na(area)] <- 0
  list(dhw=unname(sums[m,1]/area),area=unname(area))
}
reef_mean <- function(values,w,ids) {
  round(reef_stats(values,w,ids)$dhw,1)
}
daily_path <- function(folder,day) {
  file.path(folder,format(day,"CRW_DHW_%Y-%m.csv"))
}
daily_header <- "date,ID,dhw,valid_area_fraction"
check_month <- function(file,day,ids) {
  if(!file.exists(file)) stop("Daily archive missing: ",file)
  x <- read.csv(file,colClasses="character",na.strings="")
  days <- seq(as.Date(format(day,"%Y-%m-01")),day,by="day")
  stopifnot(identical(names(x),strsplit(daily_header,",",fixed=TRUE)[[1]]),
            identical(x$date,rep(as.character(days),each=length(ids))),
            identical(x$ID,rep(ids,length(days))))
}
daily_records <- function(day,v,ix,w,ids,total_area) {
  if(!any(is.finite(v))) stop("No valid observations: ",day)
  stats <- reef_stats(v[ix],w,ids)
  if(mean(is.finite(stats$dhw))<=.95) stop("Insufficient daily coverage: ",day)
  data.frame(date=as.character(day),ID=ids,dhw=round(stats$dhw,3),
                          valid_area_fraction=round(stats$area/total_area,6))
}
update_crw <- function(path="../data/CRW_DHWmax.csv",weights="weights.csv",
                       state="state.rds",first=2026L,
                       end=as.Date(Sys.time(),tz="UTC")-1,fetch=fetch_day,
                       daily="daily") {
  d <- read.csv(path,check.names=FALSE,colClasses=c(ID="character",Reef="character",lat="numeric"),na.strings="")
  w <- read.csv(weights,na.strings="",colClasses=c("character",rep("numeric",3)))
  stopifnot(!anyDuplicated(d$ID),setequal(w$ID,d$ID),all(w$m2>0),
            identical(names(d)[1:3],c("ID","Reef","lat")),as.character(first-1L)%in%names(d))
  cells <- unique(w[c("lon","lat")])
  cell_key <- function(x) paste(x$lon,x$lat)
  ix <- match(cell_key(w),cell_key(cells))
  stamp <- unname(tools::md5sum(weights))
  s <- if(file.exists(state)) readRDS(state) else
    list(day=as.Date(paste0(first,"-01-01"))-1,peak=rep(NA_real_,nrow(cells)),stamp=stamp)
  stopifnot(identical(stamp,s$stamp),length(s$peak)==nrow(cells))
  if(max(as.integer(names(d)[-(1:3)]))>as.integer(format(s$day,"%Y"))) stop("CSV ahead of checkpoint")
  start <- s$day
  if(file.exists(state)) {
    if(!identical(s$daily_start,as.Date(paste0(first,"-01-01"))))
      stop("This checkpoint lacks daily history. Replay from the original annual archive.")
    check_month(daily_path(daily,start),start,d$ID)
  }
  total_area <- reef_stats(rep(1,nrow(w)),w,d$ID)$area
  staged <- tempfile("daily-")
  dir.create(staged)
  on.exit(unlink(staged,recursive=TRUE),add=TRUE)
  while(s$day<end) {
    day <- s$day+1
    if(format(day,"%j")=="001" || format(day,"%d")=="01") message(day)
    v <- fetch(day,cells)
    if(is.null(v)) break
    stopifnot(length(v)==nrow(cells))
    # Aggregate the daily grid before updating the independent annual maximum.
    records <- daily_records(day,v,ix,w,d$ID,total_area)
    batch <- daily_path(staged,day)
    if(!file.exists(batch)) {
      previous <- daily_path(daily,day)
      if(format(day,"%d")=="01") {
        if(file.exists(previous)) stop("Daily CSV ahead of checkpoint: ",previous)
        writeLines(daily_header,batch)
      } else stopifnot(file.copy(previous,batch))
    }
    write.table(records,batch,sep=",",append=TRUE,col.names=FALSE,row.names=FALSE)
    if(format(day,"%j")=="001") s$peak[] <- NA_real_
    s$peak <- pmax(s$peak,v,na.rm=TRUE)
    s$day <- day
    if(day==end || format(day+1,"%j")=="001")
      d[[format(day,"%Y")]] <- reef_mean(s$peak[ix],w,d$ID)
  }
  if(s$day==start) return(invisible(FALSE))
  yr <- format(s$day,"%Y")
  d[[yr]] <- reef_mean(s$peak[ix],w,d$ID)
  stopifnot(mean(is.finite(d[[yr]]))>.95)
  # Preserve the original CSV bytes for historical fields, including the missing ID.
  lines <- readLines(path)
  stopifnot(length(lines)==nrow(d)+1)
  for(y in as.character(first:as.integer(yr))) {
    field <- c(paste0('"',y,'"'),as.character(d[[y]]))
    if(endsWith(lines[1],field[1])) lines <- sub(",[^,]*$","",lines)
    if(!grepl(field[1],lines[1],fixed=TRUE)) lines <- paste(lines,field,sep=",")
  }
  if(!dir.exists(daily)) dir.create(daily,recursive=TRUE)
  for(batch in list.files(staged,full.names=TRUE)) {
    stopifnot(file.copy(batch,daily,overwrite=TRUE))
  }
  s$daily_start <- as.Date(paste0(first,"-01-01"))
  writeLines(lines,path)
  saveRDS(s,state)
  writeLines(as.character(s$day),paste0(path,".date"))
  message("Processed through ",s$day)
  invisible(TRUE)
}
if(sys.nframe()==0L) update_crw()
