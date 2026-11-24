module GenDepApp
helper() = 1
other() = 1
# The generator of `g` runs `helper`: an edit of `helper` changes the body of `g`.
@generated function g(x)
    v = helper()
    return :(x + $v)
end
@generated function h(x)
    return :(x * 2)
end
use() = (g(1), h(1), other())
end
