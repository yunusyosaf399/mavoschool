#include "school_pdf_renderer.h"
#include <unknwn.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.UI.h>
#include <flutter/standard_method_codec.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <iomanip>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {
using flutter::EncodableMap;
using flutter::EncodableValue;
using winrt::Windows::Storage::Streams::InMemoryRandomAccessStream;
using winrt::Windows::Storage::Streams::DataWriter;
using winrt::Windows::Data::Pdf::PdfDocument;
using winrt::Windows::Data::Pdf::PdfPageRenderOptions;
using namespace winrt::Windows::Graphics::Imaging;
template<class T> const T* Arg(const EncodableMap* args,const char* key) {
  if(!args)return nullptr;
  auto it=args->find(EncodableValue(key));
  return it==args->end()?nullptr:std::get_if<T>(&it->second);
}
struct Raster {
  std::vector<uint8_t> pixels;
  int width=0,height=0,page=0,count=0;
  double points_width=0,points_height=0;
};
struct Apartment {
  Apartment(){winrt::init_apartment(winrt::apartment_type::multi_threaded);}
  ~Apartment(){winrt::uninit_apartment();}
};
// Called on a worker with its own MTA; no disk, PDFium or Flutter calls.
Raster Render(const std::vector<uint8_t>& bytes,int requested,int long_edge,int dpi) {
  Apartment apartment;
  InMemoryRandomAccessStream input;
  DataWriter writer(input);
  writer.WriteBytes(winrt::array_view<const uint8_t>(bytes));
  writer.StoreAsync().get();
  writer.FlushAsync().get();
  writer.DetachStream();
  input.Seek(0);
  auto pdf=PdfDocument::LoadFromStreamAsync(input).get();
  const auto count=pdf.PageCount();
  if(count==0||count>10000)throw std::runtime_error("Invalid PDF page count.");
  const auto page_number=std::min(std::max(requested,1),static_cast<int>(count));
  auto page=pdf.GetPage(static_cast<uint32_t>(page_number-1));
  const auto size=page.Size(); // Windows DIPs (96/inch), PDF points are 72/inch.
  if(!std::isfinite(size.Width)||!std::isfinite(size.Height)||size.Width<=0||size.Height<=0)
    throw std::runtime_error("Invalid PDF page dimensions.");
  const double factor=dpi>0?static_cast<double>(dpi)/96.0:
    static_cast<double>(long_edge)/std::max(size.Width,size.Height);
  const double w=size.Width*factor,h=size.Height*factor;
  if(!std::isfinite(w)||!std::isfinite(h)||w>6000||h>6000)
    throw std::runtime_error("PDF page exceeds rendering size limit.");
  PdfPageRenderOptions options;
  options.DestinationWidth(static_cast<uint32_t>(std::max(1.0,std::round(w))));
  options.DestinationHeight(static_cast<uint32_t>(std::max(1.0,std::round(h))));
  options.BackgroundColor(winrt::Windows::UI::Color{255,255,255,255});
  options.BitmapEncoderId(BitmapEncoder::BmpEncoderId());
  InMemoryRandomAccessStream output;
  page.RenderToStreamAsync(output,options).get();
  output.Seek(0);
  auto decoder=BitmapDecoder::CreateAsync(output).get();
  const uint32_t width=decoder.PixelWidth(),height=decoder.PixelHeight();
  if(width==0||height==0||width>6000||height>6000)
    throw std::runtime_error("Unexpected rendered dimensions.");
  auto provider=decoder.GetPixelDataAsync(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Ignore,
    BitmapTransform(),ExifOrientationMode::IgnoreExifOrientation,ColorManagementMode::DoNotColorManage).get();
  auto pixels=provider.DetachPixelData();
  if(pixels.size()!=static_cast<size_t>(width)*height*4)
    throw std::runtime_error("Unexpected rendered pixel count.");
  Raster raster;
  raster.pixels.assign(pixels.begin(),pixels.end());
  raster.width=static_cast<int>(width);raster.height=static_cast<int>(height);
  raster.page=page_number;raster.count=static_cast<int>(count);
  raster.points_width=static_cast<double>(size.Width)*.75;
  raster.points_height=static_cast<double>(size.Height)*.75;
  return raster;
}
}
struct SchoolPdfRenderer::Job {
  std::mutex mutex;
  int id=0;
  bool done=false;
  std::string error;
  Raster raster;
};
SchoolPdfRenderer::SchoolPdfRenderer(flutter::BinaryMessenger* messenger) {
  channel_=std::make_unique<flutter::MethodChannel<EncodableValue>>(
    messenger,"suffah/pdf_render",&flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call,auto result){Handle(call,std::move(result));});
}
SchoolPdfRenderer::~SchoolPdfRenderer(){channel_->SetMethodCallHandler(nullptr);}
void SchoolPdfRenderer::Handle(const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  const auto* args=call.arguments()?std::get_if<EncodableMap>(call.arguments()):nullptr;
  if(call.method_name()=="start"){
    const auto* bytes=Arg<std::vector<uint8_t>>(args,"bytes");
    const auto* page=Arg<int32_t>(args,"page");
    const auto* edge=Arg<int32_t>(args,"longEdge");
    const auto* dpi=Arg<int32_t>(args,"dpi");
    if(!bytes||bytes->empty()||bytes->size()>100u*1024u*1024u||!page||*page<1||
       !edge||*edge<256||*edge>2400||!dpi||(*dpi!=0&&*dpi!=150&&*dpi!=200&&*dpi!=300)){
      result->Error("argument","Invalid PDF render request.");return;
    }
    if(job_){
      std::lock_guard<std::mutex> lock(job_->mutex);
      if(!job_->done){result->Error("busy","A previous native PDF render is still finishing.");return;}
    }
    auto job=std::make_shared<Job>();
    job->id=++next_id_;
    try{
      std::thread([job,data=*bytes,number=*page,long_edge=*edge,quality=*dpi](){
        Raster raster;std::string error;
        try{raster=Render(data,number,long_edge,quality);}
        catch(const winrt::hresult_error& e){error=winrt::to_string(e.message());}
        catch(const std::exception& e){error=e.what();}
        catch(...){error="Unknown Windows PDF rendering failure.";}
        std::lock_guard<std::mutex> lock(job->mutex);
        job->raster=std::move(raster);job->error=std::move(error);job->done=true;
      }).detach();
      job_=job;
      result->Success(EncodableValue(job->id));
    }catch(const std::exception& e){result->Error("worker",e.what());}
    return;
  }
  if(call.method_name()=="poll"){
    const auto* id=Arg<int32_t>(args,"id");
    auto job=job_;
    if(!id||!job||job->id!=*id){result->Error("stale","PDF render request expired.");return;}
    std::lock_guard<std::mutex> lock(job->mutex);
    if(!job->done){result->Success();return;}
    job_.reset();
    if(!job->error.empty()){result->Error("render",job->error);return;}
    auto& r=job->raster;
    result->Success(EncodableValue(EncodableMap{
      {EncodableValue("pixels"),EncodableValue(std::move(r.pixels))},
      {EncodableValue("width"),EncodableValue(r.width)},
      {EncodableValue("height"),EncodableValue(r.height)},
      {EncodableValue("page"),EncodableValue(r.page)},
      {EncodableValue("count"),EncodableValue(r.count)},
      {EncodableValue("pointsWidth"),EncodableValue(r.points_width)},
      {EncodableValue("pointsHeight"),EncodableValue(r.points_height)}
    }));
    return;
  }
  result->NotImplemented();
}

// Actual WinRT renderer smoke test, runnable before Flutter/Firebase startup.
int SchoolPdfRendererSmokeTest(){
  try{
    const std::string drawing="0 0 0 rg 20 20 100 100 re f\n";
    const std::vector<std::string> objects={
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << >> /Contents 5 0 R >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 842 595] /Resources << >> /Contents 5 0 R >>",
      "<< /Length "+std::to_string(drawing.size())+" >>\nstream\n"+drawing+"endstream"
    };
    std::string pdf="%PDF-1.4\n";
    std::vector<size_t> offsets;
    for(size_t i=0;i<objects.size();++i){
      offsets.push_back(pdf.size());
      pdf+=std::to_string(i+1)+" 0 obj\n"+objects[i]+"\nendobj\n";
    }
    const auto xref=pdf.size();
    std::ostringstream table;
    table<<"xref\n0 6\n0000000000 65535 f \n";
    for(const auto offset:offsets)table<<std::setw(10)<<std::setfill('0')<<offset<<" 00000 n \n";
    table<<"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n"<<xref<<"\n%%EOF\n";
    pdf+=table.str();
    const std::vector<uint8_t> bytes(pdf.begin(),pdf.end());
    const auto first=Render(bytes,1,1000,0);
    const auto second=Render(bytes,2,1000,150);
    if(first.count!=2||first.page!=1||first.height!=1000||first.width>=first.height||
       second.page!=2||second.width<=second.height)return 2;
    for(size_t i=0;i+3<first.pixels.size();i+=4)
      if(first.pixels[i]<30&&first.pixels[i+1]<30&&first.pixels[i+2]<30)return 0;
    return 3;
  }catch(...){return 1;}
}
