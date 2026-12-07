data Shape:
#    ^^^^^ @Shape
# <- diagnostic -> nothing
#    ^^^^^ rename newName=Figure -> @self @Shape-use @Shape-cases @is-Shape=is-Figure
  | circle(radius :: Number)
#   ^^^^^^ @circle
#          ^^^^^^ references -> @self
#          ^^^^^^ rename newName=r -> refused
#                    ^^^^^^ rename newName=Num -> refused
#   ^^^^^^ rename newName=ring -> refused
  | square(side :: Number)
#   ^^^^^^ @square
end

area :: (Shape -> Number)
# <- @area-contract
# <- definition -> @area-contract @area-fun
#        ^^^^^ @Shape-use
#        ^^^^^ definition -> @Shape
fun area(s):
#   ^^^^ @area-fun
#   ^^^^ definition -> @area-contract @area-fun
#        ^ @s
  cases(Shape) s:
#       ^^^^^ @Shape-cases
#       ^^^^^ references -> @Shape @Shape-use @self
#              ^ definition -> @s
    | circle(r) => 3 * r * r
#            ^ @r
#                      ^ @r-use
#                      ^ definition -> @r
#                          ^ references -> @r @r-use @self
    | square(w) => w * w
#            ^ @w
#                  ^ definition -> @w
  end
end

area(square(2))
# <- definition -> @area-contract @area-fun
# <- references -> @area-contract @area-fun @self
# <- rename newName=size -> @area-contract @area-fun @self
#    ^^^^^^ definition -> @square
circle(1)
# <- references -> @circle @self
is-circle(square(1))
# <- definition -> @circle
# <- references -> @self
# <- rename newName=is-round -> refused
# <- prepareRename -> refused
# <- @is-circle
#  ^ origin -> @is-circle
is-Shape(square(1))
# <- @is-Shape
# <- rename newName=is-Figure -> @Shape=Figure @Shape-use=Figure @Shape-cases=Figure @self
# <- rename newName=Figure -> refused
