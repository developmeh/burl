module BurlMd
  # Every `{review}` mark in *body*, in document order. Not read yet.
  def self.reviews(body : String, & : String -> String | PictureGap) : Array(Review)
    [] of Review
  end
end
