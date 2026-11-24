module DocEditApp

"The text of before."
new_text(x) = x + 1

"A text that the edit removes."
no_text(x) = x + 2

"A text of a method whose signature changes."
new_signature(x::Int) = x + 3

"A text of a function that the edit removes."
removed(x) = x + 4

"A text that stays, on a function that moves."
moved(x) = x + 5

"A text of a method with a type variable, which the edit changes."
with_variable(x::T) where {T <: Real} = x + 6

end
