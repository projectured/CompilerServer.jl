module ApplyApp
macro scaled(name, k)
    esc(:($name(x) = $k * x))
end
@scaled triple 3
area(r) = r^2
end
