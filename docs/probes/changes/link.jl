out = ARGS[1]
for f in readdir(out); println("link:   ", f, " ", filesize(joinpath(out, f)), " bytes"); end
t = time()
Base.Linking.link_image(joinpath(out, "Changes.o.a"), joinpath(out, "Changes.so"))
println("link: took ", round(time() - t; digits = 3), " s; Changes.so ", filesize(joinpath(out, "Changes.so")), " bytes")
